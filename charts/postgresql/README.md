# Chart Helm do PostgreSQL (desenvolvimento e testes)

Este chart implanta um [PostgreSQL](https://www.postgresql.org/) com a imagem oficial [`docker.io/postgres`](https://hub.docker.com/_/postgres) (padrão: 18) ou, trocando a imagem, com o [PostGIS](https://hub.docker.com/r/postgis/postgis). Serve de banco para testar os outros charts deste repositório (dspace, geonetwork) no minikube e no OpenShift Local (CRC).

> **Não use em produção.** É uma instância só: não tem replicação, failover, backup, pooler de conexões nem tuning. Em produção, use um banco gerenciado ou um operador (CloudNativePG, Crunchy).

## Pré-requisitos

* Helm 3.
* Kubernetes 1.23 ou mais recente. Testado no minikube (namespace com Pod Security `restricted`) e preparado para o OpenShift/OKD (SCC `restricted-v2`).
* Um StorageClass padrão no cluster, ou `persistence.storageClass`/`persistence.existingClaim` (ou `persistence.enabled: false`, sem persistência).

O container roda como não-root (`runAsNonRoot`, sem escalação de privilégio, sem capabilities, seccomp `RuntimeDefault`).

* **UID.** A imagem oficial não declara um usuário numérico: ela sobe como root e troca para o usuário `postgres` (UID 999). O Kubernetes não aceita `runAsNonRoot` sem saber o UID, então os values padrão trazem `podSecurityContext.runAsUser: 999`, `runAsGroup: 999` e `fsGroup: 999`.
* **OpenShift/OKD.** Esses campos são removidos automaticamente (ver `global.openshift.adaptSecurityContext`), e a SCC atribui o UID. Fora do cluster, com `helm template` ou Argo CD, use `global.openshift.adaptSecurityContext: force`.
* **UID arbitrário.** A imagem funciona com qualquer UID e grupo 0. O entrypoint usa o nss_wrapper para criar um usuário falso no `/tmp`, e o `initdb` cria o diretório de dados com o UID do pod.

## Instalação

```bash
helm repo add <nome-do-repositorio> https://nds-cprm.github.io/helm-charts/
helm repo update
helm install banco <nome-do-repositorio>/postgresql
```

A partir de uma cópia deste repositório:

```bash
helm dependency build charts/postgresql
helm install banco charts/postgresql
```

Para mudar a configuração, passe um arquivo de values com `-f` (vale também no `helm upgrade`):

```bash
helm upgrade --install banco <nome-do-repositorio>/postgresql -f my-values.yaml
```

Para testar a instalação (um pod abre uma conexão TCP com o Service):

```bash
helm test banco
```

Para desinstalar:

```bash
helm uninstall banco
kubectl delete pvc data-banco-postgresql-0   # dados
kubectl delete secret banco-postgresql       # senha
```

O `helm uninstall` não apaga o PVC do StatefulSet nem o Secret da senha (`helm.sh/resource-policy: keep`). Numa reinstalação com o mesmo nome, o banco volta com os dados e a senha de antes. Apague os dois para começar do zero: um volume já inicializado ignora `auth.*`.

## Exemplos

### Banco de um chart deste repositório

O banco, o usuário (superusuário) e a senha são criados na primeira subida. Para o dspace, que precisa da extensão `pgcrypto`:

```yaml
# banco-dspace.yaml
image:
  tag: "16"            # o DSpace 8 suporta até o PostgreSQL 16
auth:
  username: dspace
  database: dspace
  password: troque-me  # ou deixe vazio para gerar
initdb:
  scripts:
    01-extensions.sql: |
      CREATE EXTENSION IF NOT EXISTS pgcrypto;
```

```bash
helm install banco charts/postgresql -n dspace -f banco-dspace.yaml
```

A aplicação se conecta em `banco-postgresql.<namespace>.svc:5432` e lê a senha do Secret `banco-postgresql`, chave `password`. Nos charts com `existingSecret`, aponte para esse Secret, por exemplo `database.existingSecret: banco-postgresql` no geonetwork.

### PostGIS

```yaml
image:
  repository: docker.io/postgis/postgis
  tag: "18-3.6"
```

A imagem do PostGIS cria as extensões `postgis`, `postgis_topology`, `fuzzystrmatch` e `postgis_tiger_geocoder` no banco de `auth.database` e no `template_postgis`. Ela usa o mesmo entrypoint e as mesmas variáveis da oficial. As tags seguem o formato `<versão do PostgreSQL>-<versão do PostGIS>` (`17-3.5`, `16-3.5`...).

A `postgis/postgis` só publica imagens `linux/amd64`. Em nós arm64, o pod não sobe (`exec format error`).

## Configuração

### Validação dos values

O chart traz um `values.schema.json`, que o Helm aplica no `install`, no `upgrade`, no `template` e no `lint`. Ele recusa, antes de criar qualquer recurso:

* a falta de `image.repository`, `containerPort`, `service.port` ou `auth.username`, e tipos ou valores inválidos (por exemplo `image.tag: 16` sem aspas, `persistence.size: 5GB`, `extraEnv` como mapa, `service.type: Foo`);
* `replicaCount` maior que 1 (o chart também falha na renderização);
* scripts de `initdb.scripts` com nome sem extensão `.sh` ou `.sql`;
* securityContext que a SCC `restricted-v2` do OpenShift/OKD (e o Pod Security `restricted`) barraria, no pod, no container e nos `extraInitContainers`/`extraContainers`: `privileged: true`, `allowPrivilegeEscalation: true`, `runAsNonRoot: false`, `runAsUser: 0`, capabilities adicionadas além de `NET_BIND_SERVICE` e seccomp diferente de `RuntimeDefault` ou `Localhost`.

Chaves que o schema não conhece são aceitas (uso como subchart).

```
Error: values don't meet the specifications of the schema(s) in the following chart(s):
postgresql:
- image.tag: Invalid type. Expected: string, given: integer
```

Os parâmetros estão agrupados por assunto. A coluna "Exemplo" usa a forma compacta do YAML (`{chave: valor}` para mapas e `[...]` para listas). O `values.yaml` traz outros exemplos comentados.

### Globais

Valem para todas as imagens e todos os pods do chart, inclusive o do `helm test`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `global.openshift.adaptSecurityContext` | `auto`, `force` ou `disabled`. Em OpenShift/OKD, remove `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions`, que a SCC atribui. | `auto` | `force` |
| `global.imageRegistry` | Substitui o registry de todas as imagens do chart, inclusive o busybox do `helm test`. Não altera `extraContainers`/`extraInitContainers`. | `""` | `harbor.example.org/dockerhub` |
| `global.imagePullSecrets` | Segredos de pull somados a `imagePullSecrets` (sem repetir), em todos os pods do chart. Nomes ou objetos `{name}`. | `[]` | `[mirror-cred]` |

### Imagem e nomes

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `image.repository` | Repositório da imagem: a oficial ou a do PostGIS. | `docker.io/postgres` | `docker.io/postgis/postgis` |
| `image.pullPolicy` | Política de pull (`IfNotPresent`, `Always`, `Never`). | `IfNotPresent` | `Always` |
| `image.tag` | Tag da imagem (em branco usa o `appVersion` do chart). Sempre entre aspas. | `""` (`18.7`) | `"16"` |
| `imagePullSecrets` | Segredos para pull de um registro privado. | `[]` | `[{name: registry-cred}]` |
| `nameOverride` | Substitui o nome do chart nos recursos. | `""` | `banco` |
| `fullnameOverride` | Substitui o nome completo dos recursos. | `""` | `dspace-db` |

### Banco

Os valores de `auth.*` e `initdb.*` só valem na primeira subida, com o volume vazio. Num banco já inicializado, trocá-los não muda nada: altere a senha com `ALTER USER` no `psql` e atualize o Secret à mão.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `auth.username` | Usuário criado na inicialização (`POSTGRES_USER`), superusuário. | `postgres` | `dspace` |
| `auth.database` | Banco criado na inicialização (`POSTGRES_DB`). Vazio: o nome do usuário. | `""` | `dspace` |
| `auth.password` | Senha, gravada no Secret `<fullname>` (chave `password`). Vazia: gerada na instalação e mantida nos upgrades. Com `helm template` ou Argo CD, informe a senha ou use `existingSecret` (a geração depende de `lookup` no cluster). | `""` | `troque-me` |
| `auth.existingSecret` | Secret já existente com a senha (aceita `tpl`). O chart não cria Secret. | `""` | `banco-senha` |
| `auth.existingSecretKeys.password` | Chave da senha no Secret existente. | `password` | `postgres-password` |
| `initdb.args` | Argumentos extras do `initdb` (`POSTGRES_INITDB_ARGS`). A imagem oficial só traz as locales `en_US.UTF-8` e `C.UTF-8`. | `""` | `"--encoding=UTF8 --locale=C.UTF-8"` |
| `initdb.scripts` | Scripts `.sh` ou `.sql` rodados em ordem alfabética na inicialização, no banco de `auth.database`. Criam o ConfigMap `<fullname>-initdb`, montado arquivo por arquivo em `/docker-entrypoint-initdb.d` (os scripts da imagem, como o do PostGIS, continuam lá). O conteúdo passa por `tpl`. | `{}` | `{01-ext.sql: "CREATE EXTENSION pgcrypto;"}` |
| `initdb.scriptsConfigMap` | ConfigMap já existente com os scripts (aceita `tpl`). Tem precedência sobre `initdb.scripts` e substitui o diretório inteiro: com o PostGIS, inclua `CREATE EXTENSION postgis` nos seus scripts. | `""` | `meus-scripts` |
| `parameters` | Parâmetros do `postgresql.conf`, passados como `-c chave=valor` (ao contrário de `auth.*`, valem em todo restart). | `{}` | `{max_connections: 200, shared_buffers: 256MB}` |

A imagem oficial aceita sem senha (`trust`) as conexões de dentro do container, pelo socket local e por `127.0.0.1`, e exige senha nas demais (`scram-sha-256`). Por isso o `psql` dentro do pod não pede senha, mas a aplicação precisa dela.

### Pod e container

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `replicaCount` | `1`, ou `0` para parar o banco sem desinstalar. O render falha acima de 1. | `1` | `0` |
| `containerPort` | Porta em que o PostgreSQL escuta (`PGPORT`; porta nomeada `postgresql`). | `5432` | `5433` |
| `resources` | Requisições e limites de recursos do container. | `{requests: {cpu: 100m, memory: 256Mi}}` | `{limits: {memory: 1Gi}}` |
| `terminationGracePeriodSeconds` | Prazo para o desligamento. O `preStop` roda `pg_ctl stop -m fast` com este prazo menos 5 s. | `60` | `120` |
| `podAnnotations` | Anotações dos pods (aceitam `tpl`). | `{}` | `{example.org/release: "{{ .Release.Name }}"}` |
| `podLabels` | Labels extras dos pods (aceitam `tpl`). Chaves iguais às de seleção, `version` e `managed-by` são ignoradas. | `{}` | `{team: geo}` |
| `startupProbe`, `livenessProbe`, `readinessProbe` | Probes do container (padrões abaixo). Os campos informados substituem os do padrão; outro handler (`tcpSocket`, `httpGet`, `grpc`) substitui o padrão inteiro; `enabled: false` desliga. | `{}` | `startupProbe: {failureThreshold: 120}` |

As três probes usam por padrão `exec` com `pg_isready -h 127.0.0.1 -U <auth.username>`:

| Probe | Padrão |
| :-- | :-- |
| `startupProbe` | `periodSeconds: 5`, `timeoutSeconds: 5`, `failureThreshold: 60` (até 5 minutos) |
| `livenessProbe` | `periodSeconds: 10`, `timeoutSeconds: 5`, `failureThreshold: 6` |
| `readinessProbe` | `periodSeconds: 10`, `timeoutSeconds: 5`, `failureThreshold: 3` |

Durante a inicialização, o entrypoint sobe um servidor temporário que só escuta no socket local. Por isso o pod só fica pronto depois de o banco ser criado e os scripts de `initdb` rodarem. Com scripts demorados, aumente `startupProbe.failureThreshold`.

O Kubernetes encerra o container com SIGTERM, que no PostgreSQL é o desligamento "smart": espera todos os clientes desconectarem. Com uma aplicação conectada, o prazo estouraria e o banco terminaria com SIGKILL, precisando de recuperação na próxima subida. O `preStop` pede o desligamento "fast" (derruba as conexões e grava o checkpoint).

### Segurança e ServiceAccount

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `podSecurityContext` | securityContext do pod. Combinado com os defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`. Os campos `runAsUser`, `runAsGroup` e `fsGroup` são removidos no OpenShift/OKD. | `{runAsUser: 999, runAsGroup: 999, fsGroup: 999}` | `{runAsUser: 1000680000, runAsGroup: 0, fsGroup: 0}` |
| `securityContext` | securityContext do container. Combinado com os defaults `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]` e `readOnlyRootFilesystem: true` (ver [Filesystem somente leitura](#filesystem-somente-leitura)). | `{}` | `{runAsGroup: 0}` |
| `serviceAccount.create` | Cria uma ServiceAccount. | `true` | `false` |
| `serviceAccount.name` | Nome da ServiceAccount (se não criada pelo chart). | `""` | `banco` |
| `serviceAccount.annotations` | Anotações da ServiceAccount. | `{}` | `{example.org/role: database}` |
| `automountServiceAccountToken` | Monta o token da ServiceAccount no pod. O PostgreSQL não chama a API do Kubernetes. | `false` | `true` |

### Service

O chart cria dois Services: `<fullname>`, usado pelas aplicações, e `<fullname>-hl`, headless, exigido pelo StatefulSet.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `service.type` | Tipo do Service principal (`ClusterIP`, `NodePort`, `LoadBalancer`). | `ClusterIP` | `NodePort` |
| `service.port` | Porta exposta. Encaminha para a porta `postgresql` do container. | `5432` | `5432` |
| `service.nodePort` | Porta fixa no nó (`NodePort`/`LoadBalancer`). | — | `30432` |
| `service.annotations`, `service.loadBalancerSourceRanges`, `service.externalTrafficPolicy`, `service.ipFamilyPolicy`... | Demais opções do Service da `common` (omitidas nos tipos que não as aceitam). | — | `loadBalancerSourceRanges: [10.0.0.0/8]` |

Para acessar do seu computador sem expor o Service, use `kubectl port-forward svc/<fullname> 5432:5432`.

### Persistência

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `persistence.enabled` | Cria o PVC `data-<fullname>-0` pelo `volumeClaimTemplates` do StatefulSet. Desabilitado, os dados ficam num `emptyDir` e se perdem quando o pod é recriado. | `true` | `false` |
| `persistence.existingClaim` | PVC já existente (aceita `tpl`). Só vale com `enabled: true`. | `""` | `dados-banco` |
| `persistence.storageClass` | `""` usa a classe padrão do cluster; `"-"` gera `storageClassName: ""`. | `""` | `standard` |
| `persistence.accessModes` | Modos de acesso. | `[ReadWriteOnce]` | `[ReadWriteOncePod]` |
| `persistence.size` | Tamanho do PVC. | `2Gi` | `10Gi` |
| `persistence.annotations` | Anotações do PVC (aceitam `tpl`). | `{}` | `{example.org/backup: "false"}` |
| `persistence.emptyDir` | Opções do `emptyDir` quando desabilitado. | `{}` | `{sizeLimit: 1Gi}` |

O volume é montado em `/var/lib/postgresql/data`, e o `PGDATA` fica na subpasta `pgdata`. O `initdb` exige um diretório vazio com permissão 0700 e dono igual ao UID do processo, e a raiz de alguns volumes tem `lost+found` ou outro dono. Isso vale para todas as versões da imagem, inclusive a 18, cujo `PGDATA` padrão mudou para `/var/lib/postgresql/18/docker`.

O `volumeClaimTemplates` de um StatefulSet é imutável. Mudar `storageClass`, `size`, `accessModes` ou `annotations` depois da instalação faz o `helm upgrade` falhar. Para mudar, desinstale, apague o PVC e instale de novo.

**Versão maior.** Trocar a versão maior do PostgreSQL (por exemplo `16` → `18`) num volume existente não funciona: o servidor recusa um `PGDATA` de outra versão. Para um banco de teste, recrie o volume e restaure um dump (`pg_dump`/`pg_restore`).

### Agendamento

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `nodeSelector` | Restringe os nós em que o pod pode ser agendado. | `{}` | `{kubernetes.io/arch: amd64}` |
| `tolerations` | Permite agendar em nós com taints. | `[]` | `[{key: dedicated, operator: Exists}]` |
| `affinity` | Regras de afinidade e anti-afinidade. | `{}` | `{nodeAffinity: {requiredDuringSchedulingIgnoredDuringExecution: …}}` |

### Extras do pod

Todos aceitam templates, por exemplo `name: "{{ .Release.Name }}-config"`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `extraHosts` | Entradas extras no `/etc/hosts` do pod (`hostAliases`). | `[]` | `[{ip: 10.0.0.5, hostnames: [db.local]}]` |
| `extraEnv` | Variáveis de ambiente extras (lista de EnvVar; aceita `valueFrom`). | `[]` | `[{name: TZ, value: America/Sao_Paulo}]` |
| `extraEnvFrom` | Carrega todas as chaves de ConfigMaps/Secrets como variáveis. | `[]` | `[{configMapRef: {name: banco-env}}]` |
| `extraVolumes` | Volumes extras do pod. | `[]` | `[{name: tmp, emptyDir: {medium: Memory}}]` |
| `extraVolumeMounts` | Pontos de montagem extras no container. Um volume montado num dos [diretórios graváveis](#filesystem-somente-leitura) substitui o `emptyDir` do chart. | `[]` | `[{name: tmp, mountPath: /tmp}]` |
| `extraInitContainers` | Init containers extras, com os defaults de securityContext do container. Com `restartPolicy: Always`, viram sidecars nativos (Kubernetes ≥ 1.29). | `[]` | `[{name: init, image: docker.io/library/busybox:1.38, command: [true]}]` |
| `extraContainers` | Containers extras no pod (sidecars). Imagens com USER root precisam de `securityContext.runAsUser` no item em Kubernetes puro. | `[]` | `[{name: sidecar, image: docker.io/library/busybox:1.38, command: [sleep, infinity]}]` |

### Filesystem somente leitura

Desde a 1.1.0, o container roda com o filesystem da imagem somente leitura (`readOnlyRootFilesystem: true`, padrão da biblioteca `common`). Além do volume de dados, a imagem grava nos caminhos abaixo, e o chart monta um `emptyDir` em cada um:

| Caminho | Conteúdo |
| :------ | :------- |
| `/var/run/postgresql` | socket Unix e o arquivo de lock dele |
| `/tmp` | `passwd`/`group` do nss_wrapper, criados pelo entrypoint quando o UID não existe na imagem (OpenShift). Sem esse volume, o pod falha com `mktemp: failed to create file via template '/tmp/tmp.XXXXXXXXXX': Read-only file system` |

Vale também para a imagem do PostGIS. Para trocar um desses `emptyDir`, monte outro volume no mesmo caminho: o do chart é omitido.

```yaml
# tmp-values.yaml
extraVolumes:
  - name: tmp
    emptyDir:
      medium: Memory
      sizeLimit: 64Mi
extraVolumeMounts:
  - name: tmp
    mountPath: /tmp
```

```bash
helm install banco <nome-do-repositorio>/postgresql -f tmp-values.yaml
```

Values da 1.0.0 que já montavam esses caminhos continuam valendo. Sidecars e init containers extras (`extraContainers`, `extraInitContainers`) também recebem `readOnlyRootFilesystem: true` por padrão: monte um volume em cada caminho em que eles gravam.

## Contribuições

Abra uma issue ou um pull request em <https://github.com/nds-cprm/helm-charts>.
