# Chart Helm do DSpace

Este chart implanta o [DSpace](https://dspace.lyrasis.org/) 8.1 no Kubernetes, em três componentes:

| Componente | Workload | Imagem padrão | Porta |
| :-- | :-- | :-- | :-- |
| `backend` (API REST, `/server`) | Deployment `<fullname>-backend` | [`ndscprm/dspace:dspace-8.1-nonroot`](https://github.com/nds-cprm/dspace-angular/tree/rigeo/docker/backend) | 8080 |
| `frontend` (interface Angular com SSR) | Deployment `<fullname>-frontend` | `dspace/dspace-angular:dspace-8.1-dist` | 4000 |
| `solr` (busca, estatísticas, OAI) | StatefulSet `<fullname>-solr` | `dspace/dspace-solr:dspace-8.1` | 8983 |

O banco PostgreSQL é sempre externo (ver [Banco de dados](#banco-de-dados)).

## Pré-requisitos

* Helm 3.
* Kubernetes 1.23 ou mais recente. Testado no minikube (namespace com Pod Security `restricted`) e preparado para o OpenShift/OKD (SCC `restricted-v2`).
* `kubectl` (ou `oc`, no OpenShift) configurado para o cluster.
* Um PostgreSQL com a extensão `pgcrypto` disponível. Para desenvolvimento e testes, use o chart [`postgresql`](../postgresql) deste repositório (ver [Instalação](#instalação)).
* Memória: o backend usa `-Xmx2000m` por padrão (`backend.jvmOptions`). Reserve pelo menos 2,5 GiB para ele.
* Um endereço público (Ingress, Route ou proxy) para a interface e a API: o navegador e o SSR do frontend acessam a API pela URL pública (`config.server`), não pelo Service.

Os containers rodam como não-root (`runAsNonRoot`, sem escalação de privilégio, sem capabilities, seccomp `RuntimeDefault`). No OpenShift/OKD, `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions` são removidos automaticamente (ver `global.openshift.adaptSecurityContext`), e o OpenShift atribui um UID aleatório, sempre com o grupo 0:

* **backend:** a imagem oficial `dspace/dspace` roda como root. A `ndscprm/dspace:dspace-8.1-nonroot` é a oficial com o usuário `1000:0`, `/dspace` gravável pelo grupo 0, `umask 0007` e log no console; funciona com UID arbitrário, desde que o grupo seja 0. O padrão é `backend.podSecurityContext` com `runAsUser: 1000`, `runAsGroup: 0` e `fsGroup: 0`: há runtimes que ignoram o grupo do `USER` da imagem (o Docker do minikube usa o grupo do `/etc/passwd`, 1000, e o DSpace não executa), e o `fsGroup` deixa volumes novos graváveis pelo grupo 0.
* **frontend:** a imagem oficial declara `USER node` (nome, não UID), por isso o padrão é `frontend.podSecurityContext.runAsUser: 1000`. Com UID arbitrário (OpenShift), o servidor não consegue gravar o `config.json` em `/app/dist/browser/assets` (`EACCES`). Use o [exemplo de filesystem somente leitura](#filesystem-somente-leitura), que monta esse diretório num volume, ou uma imagem construída com o `Dockerfile.dist` do [nds-cprm/dspace-angular](https://github.com/nds-cprm/dspace-angular/tree/rigeo).
* **solr:** a imagem declara `USER solr` (nome), por isso o padrão é `solr.podSecurityContext` com `runAsUser: 8983` e `fsGroup: 8983`. `/var/solr` é gravável pelo grupo 0, e a imagem funciona com UID arbitrário.

## Instalação

```bash
helm repo add <nome-do-repositorio> https://nds-cprm.github.io/helm-charts/
helm repo update
```

O `database` padrão aponta para o chart `postgresql` instalado com o mesmo nome de release mais `-postgresql` (host `<release>-postgresql`, Secret `<release>-postgresql`). Para um ambiente de teste:

```bash
helm install my-dspace-postgresql <nome-do-repositorio>/postgresql \
  --set auth.username=dspace --set auth.database=dspace \
  --set-string 'initdb.scripts.pgcrypto\.sql=CREATE EXTENSION IF NOT EXISTS pgcrypto;'
helm install my-dspace <nome-do-repositorio>/dspace --set config.ui.host=dspace.example.org --set ingress.enabled=true
```

A partir de uma cópia deste repositório, rode antes `helm dependency build charts/dspace` e use `charts/dspace` no lugar de `<nome-do-repositorio>/dspace`.

Para mudar a configuração, passe um arquivo de values com `-f` (vale também no `helm upgrade`):

```bash
helm upgrade --install my-dspace <nome-do-repositorio>/dspace -f my-values.yaml
```

O primeiro início leva alguns minutos: o init container `database-migrate` cria as tabelas, e o frontend espera a API responder. Para criar o administrador:

```bash
kubectl exec deploy/my-dspace-backend -c backend -- \
  /dspace/bin/dspace create-administrator -e admin@example.org -f Admin -l DSpace -p '<senha>' -c pt_BR
```

O `kubectl exec` não passa pelo entrypoint da imagem e roda com `umask 0022`. Comandos que gravam arquivos (importação, `filter-media`, sitemaps, exportações) devem passar por ele, para os arquivos ficarem graváveis pelo grupo 0 e um pod com outro UID continuar usando-os:

```bash
kubectl exec deploy/my-dspace-backend -c backend -- \
  /usr/local/bin/dspace-entrypoint /dspace/bin/dspace filter-media
```

Para testar a instalação (três pods consultam a API, a interface e o Solr pelos Services):

```bash
helm test my-dspace
```

Para desinstalar:

```bash
helm uninstall my-dspace
```

Os PVCs do backend têm `keep: true` por padrão e continuam no namespace depois do `helm uninstall`, assim como o PVC do Solr (`data-<fullname>-solr-0`), criado pelo StatefulSet. Apague-os com `kubectl delete pvc` se não precisar mais dos dados.

## Configuração

### Validação dos values

O chart traz um `values.schema.json`, que o Helm aplica no `install`, no `upgrade`, no `template` e no `lint`. Ele recusa, antes de criar qualquer recurso:

* a falta de `config.ui.host`, `database.host`, `database.name` ou `database.username`, e tipos ou valores inválidos (por exemplo `backend.service.type: Foo`, `extraEnv` como mapa em vez de lista, `image.tag: 8` sem aspas, `size: 5GB`, `config.ui.path` sem `/` no início, `frontend.pm2Instances: muitos`);
* `solr.enabled: false` sem `solr.url`, `autoscaling.enabled: true` sem `maxReplicas` e `strategy.type: Recreate` com `strategy.rollingUpdate`;
* securityContext que a SCC `restricted-v2` do OpenShift/OKD (e o Pod Security `restricted`) barraria, no pod, no container e nos `extraInitContainers`/`extraContainers` de cada componente: `privileged: true`, `allowPrivilegeEscalation: true`, `runAsNonRoot: false`, `runAsUser: 0`, capabilities adicionadas além de `NET_BIND_SERVICE` e seccomp diferente de `RuntimeDefault` ou `Localhost`.

Chaves que o schema não conhece são aceitas, com exceção das que vieram da 0.x, que o chart recusa com uma mensagem própria: `services`, `config.db`, `config.solr`, `config.jvm`, `config.dir` e `ingress.host` (ver [Atualização a partir da 0.x](#atualização-a-partir-da-0x)). A falta de senha do banco (`database.password` ou `database.existingSecret`) também é recusada pelo chart.

```
Error: values don't meet the specifications of the schema(s) in the following chart(s):
dspace:
- solr: Must validate "then" as "if" was valid
- solr.url: String length must be greater than or equal to 1
```

Os parâmetros estão agrupados por assunto. A coluna "Exemplo" usa a forma compacta do YAML (`{chave: valor}` para mapas e `[...]` para listas). Os parâmetros por componente aparecem como `<c>.` e valem para `backend`, `frontend` e `solr`, salvo indicação. O `values.yaml` traz outros exemplos comentados.

### Globais

Valem para todas as imagens e todos os pods do chart, inclusive os do `helm test` e os init containers de espera.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `global.openshift.adaptSecurityContext` | `auto`, `force` ou `disabled`. Em OpenShift/OKD, remove `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions`, que a SCC atribui. | `auto` | `force` |
| `global.imageRegistry` | Substitui o registry de todas as imagens do chart (mirror, proxy cache, registry interno). Não altera `extraContainers`/`extraInitContainers`. | `""` | `harbor.example.org/dockerhub` |
| `global.imagePullSecrets` | Segredos de pull somados aos de cada componente (sem repetir). Nomes ou objetos `{name}`. | `[]` | `[mirror-cred]` |

### Endereços públicos

Os endereços viram `dspace.server.url`, `dspace.ui.url` e `dspace.name` no backend, as variáveis `DSPACE_REST_*` e `DSPACE_UI_*` no frontend e as regras do Ingress. Precisam ser os endereços que o navegador usa.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `config.name` | Nome do repositório (`dspace.name`). | `DSpace Started with Helm` | `Repositório Institucional` |
| `config.https` | URLs com `https`. Também ligado quando há `tlsSecretName` em `server` ou `ui`. Use com TLS terminado fora do Ingress (Route `edge` do OpenShift, proxy). | `false` | `true` |
| `config.proxiesTrustedIPRanges` | Faixas de IP de proxies confiáveis (`proxies.trusted.ipranges`). | `""` | `10.128.0.0/14` |
| `config.ui.host` | Host público da interface (aceita `tpl`). Obrigatório. | `dspace.local` | `repositorio.example.org` |
| `config.ui.path` | Caminho da interface. | `/` | `/` |
| `config.ui.tlsSecretName` | Secret TLS do host da interface no Ingress. | `""` | `repositorio-tls` |
| `config.ui.configFile` | Conteúdo do `config.yml` da interface (aceita `tpl`), montado em `/app/config/config.yml`. Vazio: o da imagem. | `""` | `"themes: [{name: dspace}]"` |
| `config.server.host` | Host público da API (aceita `tpl`). Vazio: o mesmo de `config.ui.host`. | `""` | `api.example.org` |
| `config.server.port` | Porta pública da API (`DSPACE_REST_PORT`). Vazio: 443 com `https`, 80 sem. | `""` | `8443` |
| `config.server.path` | Caminho da API. | `/server` | `/server` |
| `config.server.tlsSecretName` | Secret TLS do host da API no Ingress. | `""` | `repositorio-tls` |

### Banco de dados

O backend usa um PostgreSQL externo, com a extensão `pgcrypto` já criada no banco do DSpace (`CREATE EXTENSION pgcrypto;`, como superusuário). O DSpace não a cria: sem ela, o init container `database-migrate` falha com `A supported version (>=1.1) of the 'pgcrypto' extension must be installed!`. Com o chart `postgresql`, use um script de `initdb`, como no exemplo da [Instalação](#instalação). A senha fica num Secret: o do chart `postgresql` (padrão), outro Secret existente (`database.existingSecret`) ou o `<fullname>-backend-db`, criado pelo chart a partir de `database.password` quando `existingSecret` está vazio. Mudanças no Secret criado pelo chart reiniciam o backend; mudanças num `existingSecret`, não.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `database.host` | Host do PostgreSQL (aceita `tpl`). | `"{{ .Release.Name }}-postgresql"` | `postgres.banco.svc` |
| `database.port`, `database.name`, `database.username` | Conexão. | `5432`, `dspace`, `dspace` | `name: repositorio` |
| `database.password` | Senha (Secret criado pelo chart). Só vale com `existingSecret: ""`. | `""` | `troque-me` |
| `database.existingSecret` | Secret já existente com a senha (aceita `tpl`). | `"{{ .Release.Name }}-postgresql"` | `dspace-db` |
| `database.existingSecretKeys.password` | Chave da senha no Secret existente. | `password` | `db-password` |
| `backend.waitForDatabase.enabled`, `.timeout` | Init container que espera o banco aceitar conexões (TCP) antes da migração. `timeout` em segundos (`0`: sem limite). | `true`, `300` | `timeout: 600` |

```yaml
database:
  host: postgres.banco.svc
  name: dspace
  username: dspace
  existingSecret: dspace-db
  existingSecretKeys:
    password: db-password
```

### Ingress

Com `ingress.enabled`, o chart cria o Ingress `<fullname>` a partir de `config.*`: `config.ui.path` vai para o Service do frontend e `config.server.path` para o do backend. Hosts iguais ficam numa regra só, com os dois caminhos; cada `tlsSecretName` vira um item de `tls` com os hosts que o usam.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `ingress.enabled` | Cria o Ingress. | `false` | `true` |
| `ingress.className` | Classe do Ingress (`openshift-default` no OpenShift). | `""` | `nginx` |
| `ingress.annotations` | Anotações do Ingress (aceitam `tpl`). | `{}` | `{nginx.ingress.kubernetes.io/proxy-body-size: 512m}` |

### Imagem e nomes

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `<c>.image.repository` | Repositório da imagem. | ver [a tabela do início](#chart-helm-do-dspace) | `harbor.example.org/ndscprm/dspace` |
| `<c>.image.tag` | Tag. Vazio: `<appVersion>-nonroot` (backend), `<appVersion>-dist` (frontend), `<appVersion>` (solr). Sempre entre aspas. | `""` | `"dspace-8.1-nonroot-20261216-120000"` |
| `<c>.image.pullPolicy` | `IfNotPresent`, `Always` ou `Never`. | `IfNotPresent` | `Always` |
| `imagePullSecrets`, `<c>.imagePullSecrets` | Segredos de pull: os da raiz valem para todos os componentes. | `[]` | `[{name: registry-cred}]` |
| `nameOverride`, `fullnameOverride` | Nome do chart e nome completo dos recursos (os componentes recebem `-backend`, `-frontend` e `-solr`). | `""` | `fullnameOverride: repositorio` |

### Pod e container

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `backend.replicaCount`, `frontend.replicaCount` | Réplicas (sem autoscaling). O Solr tem uma réplica só. Mais de uma réplica do backend precisa de `ReadWriteMany` nos volumes. | `1` | `2` |
| `backend.strategy` | Estratégia do Deployment. Com volumes `ReadWriteOnce`, use `Recreate`: o pod novo não monta o volume em outro nó enquanto o antigo existir. | `{}` | `{type: Recreate}` |
| `backend.jvmOptions` | Opções da JVM (`JDK_JAVA_OPTIONS`). Ajuste o heap junto com `backend.resources.limits.memory`. | `-Xmx2000m -Djava.net.preferIPv4Stack=true -Djava.net.preferIPv4Addresses=true` | `"-Xmx3g"` |
| `frontend.pm2Instances` | Processos do pm2. Vazio: o da imagem (`max`, um processo por CPU do nó, sem respeitar o limite do pod). Prefira um número pequeno e escale com `replicaCount`. | `""` | `"2"` |
| `<c>.containerPort` | Porta do container (porta nomeada `http`). | `8080`, `4000`, `8983` | `8080` |
| `<c>.resources` | Requisições e limites. | `{}` | `{requests: {cpu: 500m, memory: 2560Mi}, limits: {memory: 3Gi}}` |
| `<c>.podAnnotations` | Anotações dos pods (aceitam `tpl`). | `{}` | `{example.org/scrape: "false"}` |
| `<c>.podLabels` | Labels extras dos pods (aceitam `tpl`). Chaves iguais aos labels de seleção são ignoradas. | `{}` | `{team: repositorio}` |
| `<c>.startupProbe`, `<c>.livenessProbe`, `<c>.readinessProbe` | Probes (padrões em [Probes](#probes)). Os campos informados substituem os do padrão; `httpGet` é combinado com o padrão; outro handler substitui o padrão inteiro; `enabled: false` desliga. | `{}` | `startupProbe: {failureThreshold: 60}` |
| `frontend.waitForBackend.enabled`, `.timeout` | Init container que espera a API do backend responder (pelo Service) antes de subir a interface. | `true`, `600` | `enabled: false` |

#### Probes

| Componente | Probe | Padrão | Por quê |
| :-- | :-- | :-- | :-- |
| backend | `startupProbe` | `httpGet` em `<server.path>/api`, `periodSeconds: 10`, `failureThreshold: 30` | Até 5 minutos para o Spring Boot subir. |
| backend | `livenessProbe` | o mesmo `httpGet`, `periodSeconds: 30`, `timeoutSeconds: 10` | A raiz da API não consulta o banco: um banco fora do ar não reinicia o pod. O `/actuator/health` responde 200 mesmo com status `DOWN`, por isso não é usado. |
| backend | `readinessProbe` | `httpGet` em `<server.path>/api/core/sites`, `periodSeconds: 15`, `timeoutSeconds: 10` | Responde 500 com o banco fora do ar: o pod sai do Service até o banco voltar. |
| frontend | as três | `httpGet` em `<ui.path>/assets/images/favicon.ico` | Arquivo estático servido pelo Express. As páginas renderizadas no servidor dependem da API e podem demorar. |
| solr | `startupProbe`, `livenessProbe` | `httpGet` em `/solr/admin/info/system` | Responde enquanto o Solr está de pé. |
| solr | `readinessProbe` | `httpGet` em `/solr/search/admin/ping` | Só passa com o core `search` carregado. |

### Segurança e ServiceAccount

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `<c>.podSecurityContext` | securityContext do pod, combinado com os defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`. | backend `{runAsUser: 1000, runAsGroup: 0, fsGroup: 0}`; frontend `{runAsUser: 1000}`; solr `{runAsUser: 8983, fsGroup: 8983}` | `{fsGroup: 0}` |
| `<c>.securityContext` | securityContext do container, combinado com os defaults `allowPrivilegeEscalation: false` e `capabilities.drop: [ALL]`. Vale também para os init containers do backend. | `{}` | `{readOnlyRootFilesystem: true}` |
| `serviceAccount.create` | Cria a ServiceAccount `<fullname>`, usada pelos três componentes. | `true` | `false` |
| `serviceAccount.name` | Nome da ServiceAccount (se não criada pelo chart). | `""` | `dspace` |
| `serviceAccount.annotations` | Anotações da ServiceAccount. | `{}` | `{example.org/role: repository}` |
| `automountServiceAccountToken`, `<c>.automountServiceAccountToken` | Monta o token da ServiceAccount nos pods. O DSpace não chama a API do Kubernetes. | `false` | `true` |

### Services

Cada componente tem um Service (`<fullname>-backend`, `-frontend`, `-solr`), que encaminha para a porta `http` do container. Aceitam as mesmas opções do Service da biblioteca `common` (`sessionAffinity`, `externalTrafficPolicy`, opções de `LoadBalancer`, `ipFamilyPolicy`...), que só aparecem no manifesto quando informadas.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `<c>.service.type` | `ClusterIP`, `NodePort` ou `LoadBalancer`. | `ClusterIP` | `NodePort` |
| `<c>.service.port` | Porta exposta pelo Service. | `8080`, `4000`, `8983` | `80` |
| `<c>.service.annotations` | Anotações do Service. | — | `{example.org/expose: "false"}` |

### Persistência

O backend tem dois volumes, com o mesmo contrato de values (`backend.persistence.assetstore` e `backend.persistence.config`); o Solr guarda os cores no PVC `data-<fullname>-solr-0`, criado pelo `volumeClaimTemplates` do StatefulSet.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `backend.persistence.assetstore.*` | Arquivos depositados (`/dspace/assetstore`), PVC `<fullname>-backend-assetstore`. Desabilitado, é um `emptyDir`, perdido quando o pod é recriado. | `enabled: true`, `1Gi` | `size: 50Gi` |
| `backend.persistence.config.*` | Configuração (`/dspace/config`), PVC `<fullname>-backend-config`. Desabilitado, o backend usa a config da imagem. | `enabled: true`, `1Gi` | `enabled: false` |
| `backend.persistence.config.copyFromImage` | Init container `copy-config`, que copia a config da imagem para o volume a cada início: só arquivos que faltam ou que são mais antigos no volume (as edições feitas no volume são mantidas, e arquivos novos de uma imagem nova entram). `false`: o volume já tem a config e o init container não roda. | `true` | `false` |
| `solr.persistence.*` | Dados dos cores (`/var/solr/data`). O core `statistics` guarda as estatísticas de acesso, que não podem ser reconstruídas. O `volumeClaimTemplates` é imutável: mudar estes campos depois da instalação faz o `helm upgrade` falhar. | `enabled: true`, `1Gi` | `size: 10Gi` |

Campos de cada volume:

| Campo | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `enabled` | Cria o PVC. | `true` | `false` |
| `existingClaim` | PVC já existente (aceita `tpl`); o chart não cria PVC. | `""` | `dspace-assetstore` |
| `storageClass` | `""` usa a classe padrão do cluster; `"-"` gera `storageClassName: ""` (só liga a PVs pré-criados). | `""` | `"-"` |
| `accessModes` | Modos de acesso. | `[ReadWriteOnce]` | `[ReadWriteMany]` |
| `size` | Tamanho do PVC. | `1Gi` | `50Gi` |
| `volumeName` | Liga o PVC a um PV específico (backend). | `""` | `dspace-assetstore-pv` |
| `annotations`, `labels` | Anotações e labels do PVC (aceitam `tpl`; `labels` só no backend). | `{}` | `annotations: {example.org/backup: "true"}` |
| `keep` | Mantém o PVC no `helm uninstall` (backend). | `true` | `false` |
| `emptyDir` | Opções do `emptyDir` quando desabilitado. | `{}` | `{sizeLimit: 1Gi}` |

Com UID arbitrário (OpenShift), os volumes precisam ser graváveis pelo grupo 0. A imagem do backend grava com `umask 0007` e grupo 0, então os arquivos continuam acessíveis quando o UID muda.

### Solr

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `solr.enabled` | Cria o StatefulSet e o Service do Solr. A cada início, o container cria os cores que faltam (`authority`, `oai`, `search`, `statistics`, `qaevent`, `suggestion`) e atualiza a configuração deles a partir da imagem, com `umask 0007` (arquivos graváveis pelo grupo, para outro UID do grupo 0 continuar usando os cores). | `true` | `false` |
| `solr.url` | URL de um Solr externo, com `/solr` no fim (aceita `tpl`). Obrigatória com `solr.enabled: false`. | `""` | `http://solr.busca.svc:8983/solr` |

### Tarefas agendadas

Cada item de `scheduledTasks.tasks` vira um CronJob `<fullname>-task-<name>` que roda `/dspace/bin/dspace <dspaceCommand>`. O Job herda do backend:

* a imagem e o ConfigMap de configuração;
* o Secret do banco;
* os PVCs `assetstore` e `config`;
* `extraEnv`, `extraEnvFrom`, `extraVolumes`, `extraVolumeMounts` e `extraHosts`;
* o securityContext;
* `nodeSelector`, `tolerations` e `affinity`.

Ele não herda `extraInitContainers` nem `extraContainers`, porque um sidecar impediria o Job de terminar. Os pods das tarefas têm o label `app.kubernetes.io/component: task-<name>`, então não viram endpoints do Service do backend.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `scheduledTasks.tasks[].name` | Nome DNS da tarefa. O nome do CronJob (`<fullname>-task-<name>`) pode ter até 52 caracteres. | — | `index-discovery` |
| `scheduledTasks.tasks[].schedule` | Agendamento no formato do cron. | — | `"0 0 * * *"` |
| `scheduledTasks.tasks[].dspaceCommand` | Argumentos de `bin/dspace`: uma string separada por espaços ou uma lista. | — | `checker -d 2h -p` |
| `scheduledTasks.tasks[].enabled` | `false` não cria o CronJob. | `true` | `false` |
| `scheduledTasks.defaults.timeZone` | Fuso do `schedule`. Vazio usa o fuso do kube-controller-manager (em geral, UTC). Requer Kubernetes >= 1.27. | `""` | `America/Sao_Paulo` |
| `scheduledTasks.defaults.concurrencyPolicy` | `Forbid` não inicia uma execução enquanto a anterior não terminar. | `Forbid` | `Replace` |
| `scheduledTasks.defaults.startingDeadlineSeconds` | Prazo para iniciar uma execução perdida. | `600` | `""` |
| `scheduledTasks.defaults.successfulJobsHistoryLimit`, `.failedJobsHistoryLimit` | Quantos Jobs terminados ficam guardados. | `1`, `3` | `failedJobsHistoryLimit: 1` |
| `scheduledTasks.defaults.backoffLimit` | Novas tentativas em caso de falha. | `0` | `2` |
| `scheduledTasks.defaults.activeDeadlineSeconds` | Tempo máximo de uma execução, em segundos. | `""` | `7200` |
| `scheduledTasks.defaults.ttlSecondsAfterFinished` | Apaga o Job terminado depois desse tempo. | `""` | `86400` |
| `scheduledTasks.defaults.suspend` | Suspende as execuções. | `false` | `true` |
| `scheduledTasks.defaults.javaOpts` | `JAVA_OPTS` do `bin/dspace`. Vazio usa o valor da imagem (`-Xmx2000m`). | `""` | `-Xmx1g -Dfile.encoding=UTF-8` |
| `scheduledTasks.defaults.resources` | Resources do Job. Vazio usa `backend.resources`. Com só `limits`, os requests ficam iguais aos limites. | `{}` | `{requests: {memory: 512Mi}, limits: {memory: 2560Mi}}` |
| `scheduledTasks.defaults.extraEnv` | Variáveis extras, depois das do backend. | `[]` | `[{name: UMASK, value: "0002"}]` |

Cada tarefa pode sobrescrever qualquer chave de `defaults`, uma a uma:

```yaml
scheduledTasks:
  defaults:
    timeZone: America/Sao_Paulo
    javaOpts: "-Xmx1g -Dfile.encoding=UTF-8"
    resources:
      requests: {memory: 512Mi}
      limits: {memory: 1536Mi}
  tasks:
    - name: index-discovery
      schedule: "0 0 * * *"
      dspaceCommand: index-discovery
    - name: filter-media
      schedule: "0 3 * * *"
      dspaceCommand: filter-media
      javaOpts: "-Xmx3g -Dfile.encoding=UTF-8"
      resources:
        limits: {memory: 4Gi}
    - name: checker
      schedule: "0 4 * * 0"
      dspaceCommand: ["checker", "-d", "2h", "-p"]
```

Para rodar uma tarefa fora do horário: `kubectl create job --from=cronjob/<fullname>-task-index-discovery index-discovery-manual`.

* **Volumes compartilhados:** o Job monta os mesmos PVCs do backend. Com o assetstore em `ReadWriteOnce`, o pod da tarefa só sobe no nó do backend (use `ReadWriteMany` ou uma `affinity`).
* **Arquivos servidos pelo backend:** uma tarefa que gera arquivos para o backend servir (por exemplo, `generate-sitemaps` em `/dspace/sitemaps`) precisa gravá-los num PVC `ReadWriteMany` montado nos dois pods por `backend.extraVolumes`/`extraVolumeMounts`. Num `emptyDir`, os arquivos se perdem com o pod do Job.

### Escala e disponibilidade

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `<c>.autoscaling.enabled` | HorizontalPodAutoscaler (backend e frontend). O backend precisa de volumes `ReadWriteMany` para mais de uma réplica. | `false` | `true` |
| `<c>.autoscaling.minReplicas`, `.maxReplicas` | Limites de réplicas. | `1`, `3` | `maxReplicas: 4` |
| `<c>.autoscaling.targetCPUUtilizationPercentage`, `.targetMemoryUtilizationPercentage` | Alvos de uso. | `80`, — | `targetMemoryUtilizationPercentage: 80` |
| `<c>.pdb.enabled` | PodDisruptionBudget (backend e frontend). | `false` | `true` |
| `<c>.pdb.minAvailable` / `.maxUnavailable` | Informe só um (número ou porcentagem). Sem nenhum, usa `maxUnavailable: 1`. `minAvailable` >= réplicas é recusado, porque bloquearia o drain de nós. | `""` | `maxUnavailable: 1` |

### Agendamento

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `<c>.nodeSelector` | Seletor de nós. | `{}` | `{kubernetes.io/os: linux}` |
| `<c>.tolerations` | Tolerâncias a taints. | `[]` | `[{key: dedicated, operator: Exists}]` |
| `<c>.affinity` | Regras de afinidade e anti-afinidade. | `{}` | `{podAntiAffinity: …}` |

### Extras do pod

Por componente. Todos aceitam templates, por exemplo `name: "{{ .Release.Name }}-secrets"`. No backend, `extraVolumeMounts` vale também para o init container `database-migrate`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `<c>.extraHosts` | Entradas extras no `/etc/hosts` do pod (`hostAliases`). | `[]` | `[{ip: 10.0.0.5, hostnames: [db.local]}]` |
| `<c>.extraEnv` | Variáveis de ambiente extras (lista de EnvVar). No backend, qualquer propriedade do DSpace pode ser definida assim, com `__P__` no lugar de `.`. | `[]` | `[{name: mail__P__server, value: smtp.example.org}]` |
| `<c>.extraEnvFrom` | Carrega ConfigMaps/Secrets como variáveis. | `[]` | `[{secretRef: {name: dspace-mail}}]` |
| `<c>.extraVolumes` | Volumes extras do pod. | `[]` | `[{name: tmp, emptyDir: {}}]` |
| `<c>.extraVolumeMounts` | Pontos de montagem extras no container principal. | `[]` | `[{name: tmp, mountPath: /tmp}]` |
| `<c>.extraInitContainers` | Init containers extras (depois dos do chart). Cada item recebe os defaults de securityContext. | `[]` | `[{name: init, image: docker.io/library/busybox:1.38, command: [true]}]` |
| `<c>.extraContainers` | Containers extras (sidecars), com os mesmos defaults de securityContext. | `[]` | `[{name: log-shipper, image: docker.io/fluent/fluent-bit:4.0.3}]` |

### Filesystem somente leitura

Os três componentes podem rodar com o filesystem da imagem somente leitura, inclusive com UID arbitrário. Além dos volumes que o chart já monta, cada imagem grava em:

| Componente | Caminho | Conteúdo |
| :-- | :-- | :-- |
| backend | `/tmp` | temporários da JVM e do Tomcat embutido |
| backend | `/dspace/log`, `/dspace/upload`, `/dspace/var/oai`, `/dspace/sitemaps`, `/dspace/exports`, `/dspace/imports`, `/dspace/reports`, `/dspace/ctqueues`, `/dspace/ctscripts`, `/dspace/handle-server` | logs em arquivo, uploads em andamento, cache do OAI, sitemaps, exportações e importações, relatórios, filas e scripts da curadoria, servidor de handles |
| frontend | `/tmp` | `PM2_HOME` (`/tmp/.pm2`) |
| frontend | `/app/dist/browser/assets` | `config.json`, gravado a cada início. O diretório também tem os arquivos estáticos da interface: o init container `copy-assets` os copia da imagem para o volume |
| solr | `/var/solr` | `solr.xml`, logs e pid (os cores ficam no PVC em `/var/solr/data`) |
| solr | `/tmp` | temporários do Jetty |

Os diretórios de `/dspace` em `emptyDir` são perdidos quando o pod é recriado. Para manter sitemaps, exportações ou o cache do OAI, troque o `emptyDir` do caminho por um PVC.

```yaml
# readonly-values.yaml
backend:
  securityContext:
    readOnlyRootFilesystem: true
  extraVolumes:
    - {name: tmp, emptyDir: {}}
    - {name: log, emptyDir: {}}
    - {name: upload, emptyDir: {}}
    - {name: oai, emptyDir: {}}
    - {name: sitemaps, emptyDir: {}}
    - {name: exports, emptyDir: {}}
    - {name: imports, emptyDir: {}}
    - {name: reports, emptyDir: {}}
    - {name: ctqueues, emptyDir: {}}
    - {name: ctscripts, emptyDir: {}}
    - {name: handle-server, emptyDir: {}}
  extraVolumeMounts:
    - {name: tmp, mountPath: /tmp}
    - {name: log, mountPath: /dspace/log}
    - {name: upload, mountPath: /dspace/upload}
    - {name: oai, mountPath: /dspace/var/oai}
    - {name: sitemaps, mountPath: /dspace/sitemaps}
    - {name: exports, mountPath: /dspace/exports}
    - {name: imports, mountPath: /dspace/imports}
    - {name: reports, mountPath: /dspace/reports}
    - {name: ctqueues, mountPath: /dspace/ctqueues}
    - {name: ctscripts, mountPath: /dspace/ctscripts}
    - {name: handle-server, mountPath: /dspace/handle-server}

frontend:
  securityContext:
    readOnlyRootFilesystem: true
  extraVolumes:
    - name: tmp
      emptyDir: {}
    - name: assets
      emptyDir: {}
  extraVolumeMounts:
    - name: tmp
      mountPath: /tmp
    - name: assets
      mountPath: /app/dist/browser/assets
  extraInitContainers:
    - name: copy-assets
      # a mesma imagem do frontend
      image: docker.io/dspace/dspace-angular:dspace-8.1-dist
      command: ["cp", "-r", "/app/dist/browser/assets/.", "/mnt/assets/"]
      securityContext:
        readOnlyRootFilesystem: true
      volumeMounts:
        - name: assets
          mountPath: /mnt/assets

solr:
  securityContext:
    readOnlyRootFilesystem: true
  extraVolumes:
    - name: tmp
      emptyDir: {}
    - name: var-solr
      emptyDir: {}
  extraVolumeMounts:
    - name: tmp
      mountPath: /tmp
    - name: var-solr
      mountPath: /var/solr
```

```bash
helm install my-dspace <nome-do-repositorio>/dspace -f readonly-values.yaml
```

No frontend, o volume `assets` também resolve o UID arbitrário do OpenShift com a imagem oficial (o `emptyDir` é gravável pelo grupo do pod). Ao trocar `frontend.image`, troque também a imagem do `copy-assets`.

O Helm substitui listas inteiras: se outro arquivo de values também definir `extraVolumes`, `extraVolumeMounts` ou `extraInitContainers` de um componente, ele precisa repetir os itens do exemplo.

## Atualização a partir da 0.x

A 1.0.0 passou a usar a biblioteca `common` e tem mudanças incompatíveis. Faça backup do banco e dos volumes antes.

* **Banco embutido removido:** o StatefulSet `<fullname>-db` saiu, e `config.db` virou `database` (`dbName` → `name`; a senha vai para um Secret, ver [Banco de dados](#banco-de-dados)). Para continuar com os dados do banco antigo, migre-os (`pg_dump`/`pg_restore`) para um PostgreSQL externo antes do upgrade. O PVC do banco antigo não é apagado.
* **Values reorganizados:** `services.backend`, `services.frontend` e `services.solr` viraram `backend`, `frontend` e `solr`; `services.backend.pvc` virou `backend.persistence` (`className` → `storageClass`, `accessMode` → `accessModes` em lista); `services.solr.pvc` virou `solr.persistence`; `config.solr.external`/`server` viraram `solr.enabled`/`solr.url`; `config.jvm.CATALINA_OPTS` (que não tinha efeito: o DSpace 8 não usa Tomcat externo) virou `backend.jvmOptions`; `config.dir` saiu (`/dspace`, fixo). O chart recusa values com as chaves antigas.
* **storageClass dos PVCs do backend:** o nome dos PVCs não mudou. Na 0.x, `className: ""` gerava `storageClassName: ""`; na 1.0.0, `storageClass: ""` usa a classe padrão do cluster. **Para um release existente, use `storageClass: "-"`** (ou a classe que o PVC já tem): o campo é imutável, e sem isso o `helm upgrade` falha.
* **Tarefas agendadas:** `config.scheduledTasks`, que nenhum template da 0.x lia, virou `scheduledTasks.tasks` (mesmos `name`, `schedule`, `dspaceCommand` e `extraEnv`; o `JAVA_OPTS` vai em `javaOpts`). `config.forceMigrate` saiu: a migração já roda a cada início, no init container `database-migrate`. Ver [Tarefas agendadas](#tarefas-agendadas).
* **Ingress opcional:** era sempre criado; agora só com `ingress.enabled: true`. `ingress.host` saiu (os hosts vêm de `config.ui.host` e `config.server.host`).
* **Imagem do backend não-root:** a padrão passa a ser `ndscprm/dspace:dspace-8.1-nonroot`. Os volumes gravados pela imagem antiga (root) precisam ser ajustados uma vez, com um pod que monte os PVCs como root ou pelo nó: `chgrp -R 0 <volume> && chmod -R g=u <volume>`, no assetstore e na config. O mesmo vale para o PVC do Solr quando ele passa a rodar com outro UID (no OpenShift, o UID do namespace no lugar do 8983 da 0.x): os arquivos da 0.x foram gravados com `umask 022`, e o Solr não abre os cores (`write.lock`). Em volumes sem suporte a `fsGroup` (NFS, `hostPath`), o Kubernetes não ajusta essas permissões sozinho.
* **Solr:** o selector do StatefulSet mudou (`app.kubernetes.io/component: search-engine` → `solr`) e é imutável. Antes do `helm upgrade`, apague o StatefulSet sem apagar o PVC: `kubectl delete statefulset <fullname>-solr --cascade=orphan` e depois `kubectl delete pod <fullname>-solr-0`. O PVC `data-<fullname>-solr-0` é reaproveitado pelo StatefulSet novo. Os cores `qaevent` e `suggestion`, que faltavam, são criados no primeiro início.
* **Secret:** o `<fullname>-backend-credentials` saiu; a senha do banco fica no Secret do chart `postgresql`, num `existingSecret` ou no `<fullname>-backend-db` (só a chave `password`).
* **Portas e nomes:** as portas dos containers e dos Services se chamam `http`; novos values `<c>.containerPort`. Os containers se chamam `backend`, `frontend` e `solr`.
* **Espera por dependências:** os init containers com `busybox:1.28` foram trocados pelos da biblioteca (`wait-for-database`, `wait-for-backend`), com timeout.
* **securityContext não-root** por padrão, `automountServiceAccountToken: false`, probes nos três componentes e rollout automático quando os ConfigMaps ou o Secret do chart mudam.

Exemplo de values da 0.x convertido:

```yaml
# 0.x
config:
  db: {external: true, host: postgres.banco.svc, dbName: dspace, username: dspace, password: segredo}
services:
  backend:
    pvc:
      assetstore: {enabled: true, className: "", size: 50Gi, accessMode: ReadWriteOnce}
# 1.0.0
database:
  host: postgres.banco.svc
  name: dspace
  username: dspace
  password: segredo
  existingSecret: ""
backend:
  strategy: {type: Recreate}
  persistence:
    assetstore: {enabled: true, storageClass: "-", size: 50Gi, accessModes: [ReadWriteOnce]}
```

## Acesso

A interface responde em `config.ui.host` + `config.ui.path`, e a API em `config.server.host` + `config.server.path` (padrão: o mesmo host, em `/server`). Sem o Ingress do chart, exponha os Services `<fullname>-frontend` e `<fullname>-backend` nesses endereços (Route no OpenShift, proxy). As URLs aparecem no fim do `helm install` (e em `helm get notes <release>`).

## Contribuições

Abra uma issue ou um pull request em <https://github.com/nds-cprm/helm-charts>.
