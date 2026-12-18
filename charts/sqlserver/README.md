# Chart Helm do SQL Server (desenvolvimento e testes)

Este chart implanta um [Microsoft SQL Server](https://learn.microsoft.com/sql/linux/sql-server-linux-overview) com a imagem oficial sobre RHEL, [`mcr.microsoft.com/mssql/rhel/server`](https://mcr.microsoft.com/artifact/mar/mssql/rhel/server). O padrão é o SQL Server 2022 na edição Developer. Serve de banco para desenvolver e testar aplicações no minikube e no OpenShift Local (CRC).

> **Não use em produção.** É uma instância só: não tem alta disponibilidade (Always On), backup nem tuning. A edição Developer também não pode ser usada em produção.

## Pré-requisitos

* Helm 3.
* Kubernetes 1.23 ou mais recente. Testado no minikube (namespace com Pod Security `restricted`) e preparado para o OpenShift/OKD (SCC `restricted-v2`).
* Nós `linux/amd64`: a Microsoft só publica a imagem para essa arquitetura.
* Pelo menos 2 GiB de memória livre no nó. O SQL Server não sobe com menos de 2000 MB.
* Um StorageClass padrão no cluster, ou `persistence.storageClass`/`persistence.existingClaim` (ou `persistence.enabled: false`, sem persistência).

O container roda como não-root (`runAsNonRoot`, sem escalação de privilégio, seccomp `RuntimeDefault`). Detalhes:

* **UID.** A imagem declara o usuário pelo nome (`USER mssql`, UID 10001). O Kubernetes não aceita `runAsNonRoot` sem saber o UID, então os values padrão trazem `podSecurityContext.runAsUser: 10001`, `runAsGroup: 10001` e `fsGroup: 10001`.
* **OpenShift/OKD.** Esses campos são removidos automaticamente (ver `global.openshift.adaptSecurityContext`), e a SCC atribui o UID. Fora do cluster, com `helm template` ou Argo CD, use `global.openshift.adaptSecurityContext: force`.
* **UID arbitrário.** A imagem funciona com qualquer UID e grupo 0. No log aparece `whoami: cannot find name for user ID ...`, que é só um aviso.
* **Capability `NET_BIND_SERVICE`.** O binário `sqlservr` tem essa capability de arquivo (`cap_net_bind_service=ep`). Com todas as capabilities removidas, o kernel recusa a execução (`sqlservr: Operation not permitted`). Por isso o container tira todas e adiciona só essa, a única que a SCC `restricted-v2` e o Pod Security `restricted` aceitam.

## Licença

Instalar o chart significa aceitar a licença do SQL Server (`ACCEPT_EULA=Y`). Leia a [licença da edição Developer](https://go.microsoft.com/fwlink/?linkid=857698). Com `acceptEula: false`, o render falha.

A edição vem de `edition` (`MSSQL_PID`):

| Edição | Uso |
| :-- | :-- |
| `Developer` (padrão) | Gratuita, com todos os recursos, só para desenvolvimento e teste. |
| `Express` | Gratuita também em produção, com limites (10 GB por banco, 1 socket ou 4 núcleos, sem SQL Server Agent). |
| `Evaluation` | Todos os recursos por 180 dias. |
| `Standard`, `Enterprise`, `EnterpriseCore` ou uma chave de produto | Pagas: exigem licença. |

## Instalação

```bash
helm repo add <nome-do-repositorio> https://nds-cprm.github.io/helm-charts/
helm repo update
helm install banco <nome-do-repositorio>/sqlserver
```

A partir de uma cópia deste repositório:

```bash
helm dependency build charts/sqlserver
helm install banco charts/sqlserver
```

Para mudar a configuração, passe um arquivo de values com `-f` (vale também no `helm upgrade`):

```bash
helm upgrade --install banco <nome-do-repositorio>/sqlserver -f my-values.yaml
```

Para testar a instalação (um pod abre uma conexão TCP com o Service):

```bash
helm test banco
```

Para desinstalar:

```bash
helm uninstall banco
kubectl delete pvc data-banco-sqlserver-0   # dados
kubectl delete secret banco-sqlserver       # senhas
```

O `helm uninstall` não apaga o PVC do StatefulSet nem o Secret das senhas (`helm.sh/resource-policy: keep`). Numa reinstalação com o mesmo nome, o banco volta com os dados e as senhas de antes. Apague os dois para começar do zero.

## Exemplo: banco de uma aplicação

Na primeira subida, com o volume vazio, a imagem cria o banco de `auth.database` e o login de `auth.username`, dono do banco (`GRANT CONTROL`). Depois roda os scripts de `initdb.scripts` como `sa`, em ordem alfabética.

```yaml
# banco-app.yaml
auth:
  database: app
  username: app
  password: ""        # vazia: gerada
initdb:
  scripts:
    01-tabelas.sql: |
      USE app;
      CREATE TABLE dbo.itens (id int PRIMARY KEY, nome nvarchar(100));
      INSERT dbo.itens VALUES (1, N'São Paulo');
      GO
```

```bash
helm install banco charts/sqlserver -n app -f banco-app.yaml
```

A aplicação se conecta em `banco-sqlserver.<namespace>.svc,1433` com o login `app` e lê a senha do Secret `banco-sqlserver`, chave `password`. A senha do `sa` fica na chave `sa-password`.

* **Ordem.** O pod fica pronto quando o SQL Server aceita conexões. O banco, o login e os scripts são criados alguns segundos depois. Uma aplicação que suba junto pode precisar tentar de novo.
* **Erros nos scripts.** Um erro num script não impede a subida, nem os scripts seguintes: confira o log do pod (`kubectl logs banco-sqlserver-0`).
* **Aviso de login no log.** Durante a criação, a imagem testa o login do `sa` antes de a senha valer. Por isso aparece uma vez no log `Login failed for user 'SA'. Reason: An error occurred while evaluating the password`, que é inofensivo.

## Configuração

### Validação dos values

O chart traz um `values.schema.json`, que o Helm aplica no `install`, no `upgrade`, no `template` e no `lint`. Ele recusa, antes de criar qualquer recurso:

* a falta de `image.repository`, `containerPort`, `service.port` ou `edition`, e tipos ou valores inválidos (por exemplo `image.tag: 2022` sem aspas, `edition: Foo`, `memoryLimitMB: 1024`, `persistence.size: 5GB`, `extraEnv` como mapa, `service.type: Foo`);
* `replicaCount` maior que 1 (o chart também falha na renderização);
* scripts de `initdb.scripts` sem a extensão `.sql`;
* securityContext que a SCC `restricted-v2` do OpenShift/OKD (e o Pod Security `restricted`) barraria, no pod, no container e nos `extraInitContainers`/`extraContainers`: `privileged: true`, `allowPrivilegeEscalation: true`, `runAsNonRoot: false`, `runAsUser: 0`, capabilities adicionadas além de `NET_BIND_SERVICE` e seccomp diferente de `RuntimeDefault` ou `Localhost`.

A renderização também falha, com mensagem própria, com `acceptEula: false`, com `auth.username` sem `auth.database` e com senha informada fora da política do SQL Server (pelo menos 8 caracteres de 3 das 4 classes: maiúsculas, minúsculas, dígitos e símbolos).

Chaves que o schema não conhece são aceitas (uso como subchart).

```
Error: values don't meet the specifications of the schema(s) in the following chart(s):
sqlserver:
- image.tag: Invalid type. Expected: string, given: integer
```

Os parâmetros estão agrupados por assunto. A coluna "Exemplo" usa a forma compacta do YAML (`{chave: valor}` para mapas e `[...]` para listas). O `values.yaml` traz outros exemplos comentados.

### Globais

Valem para todas as imagens e todos os pods do chart, inclusive o do `helm test`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `global.openshift.adaptSecurityContext` | `auto`, `force` ou `disabled`. Em OpenShift/OKD, remove `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions`, que a SCC atribui. | `auto` | `force` |
| `global.imageRegistry` | Substitui o registry de todas as imagens do chart, inclusive o busybox do `helm test`. Não altera `extraContainers`/`extraInitContainers`. | `""` | `harbor.example.org/mcr` |
| `global.imagePullSecrets` | Segredos de pull somados a `imagePullSecrets` (sem repetir), em todos os pods do chart. Nomes ou objetos `{name}`. | `[]` | `[mirror-cred]` |

### Imagem e nomes

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `image.repository` | Repositório da imagem. | `mcr.microsoft.com/mssql/rhel/server` | `harbor.example.org/mssql/rhel/server` |
| `image.pullPolicy` | Política de pull (`IfNotPresent`, `Always`, `Never`). | `IfNotPresent` | `Always` |
| `image.tag` | Tag da imagem (em branco usa o `appVersion` do chart). Sempre entre aspas. | `""` (`2022-CU28-GDR1-rhel-9.1`) | `"2025-CU11-rhel-9.1"` |
| `imagePullSecrets` | Segredos para pull de um registro privado. | `[]` | `[{name: registry-cred}]` |
| `nameOverride` | Substitui o nome do chart nos recursos. | `""` | `banco` |
| `fullnameOverride` | Substitui o nome completo dos recursos. | `""` | `app-db` |

As tags da Microsoft fixam a atualização cumulativa (CU). A `2022-latest` muda a cada CU. Um banco aberto numa versão mais nova (por exemplo, a 2025) não volta a abrir numa mais antiga.

A readinessProbe e o preStop usam o `sqlcmd` em `/opt/mssql-tools18/bin`, que existe na imagem 2022 testada. As imagens 2019 trazem o `sqlcmd` em `/opt/mssql-tools/bin`: com elas, o pod não fica pronto e o desligamento espera o prazo inteiro. Com outra tag, confira o caminho antes (`kubectl exec ... -- ls /opt/mssql-tools18/bin`) ou troque as probes.

### SQL Server

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `acceptEula` | Aceite da licença (`ACCEPT_EULA=Y`). O render falha com `false`. | `true` | `true` |
| `edition` | Edição (`MSSQL_PID`). Ver [Licença](#licença). | `Developer` | `Express` |
| `sqlAgent` | Liga o SQL Server Agent (`MSSQL_AGENT_ENABLED`), para jobs agendados. Não existe na Express. | `true` | `false` |
| `collation` | Collation do servidor (`MSSQL_COLLATION`). Só vale na criação. Vazio: `SQL_Latin1_General_CP1_CI_AS`. | `""` | `Latin1_General_CI_AI` |
| `memoryLimitMB` | Limite de memória do SQL Server em MB (`MSSQL_MEMORY_LIMIT_MB`), no mínimo 2000. Vazio: 80% da memória que o container vê (o limite do pod, se houver). | `""` | `2048` |
| `timezone` | Fuso horário do container (`TZ`). Vazio: UTC. | `""` | `America/Sao_Paulo` |

Outras configurações do `mssql-conf` entram como variáveis `MSSQL_*` em `extraEnv`, por exemplo `MSSQL_ENABLE_HADR`.

### Banco, login e senhas

Os valores de `auth.*`, `initdb.*` e `collation` só valem na primeira subida, com `/var/opt/mssql/data` vazio. Num banco já criado, trocá-los não muda nada. Para trocar uma senha, use `ALTER LOGIN` no `sqlcmd` e atualize o Secret à mão. Se a senha do `sa` no Secret ficar diferente da do banco, a readinessProbe e o preStop falham.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `auth.saPassword` | Senha do `sa` (`MSSQL_SA_PASSWORD`), gravada no Secret `<fullname>` (chave `sa-password`). Vazia: gerada na instalação e mantida nos upgrades. Com `helm template` ou Argo CD, informe a senha ou use `existingSecret` (a geração depende de `lookup` no cluster). | `""` | `Troque-me-2026` |
| `auth.database` | Banco criado na primeira subida (`MSSQL_DB`). | `""` | `app` |
| `auth.username` | Login criado na primeira subida (`MSSQL_USER`), dono do banco de `auth.database`, que passa a ser obrigatório. | `""` | `app` |
| `auth.password` | Senha do login (`MSSQL_PASSWORD`; chave `password` do Secret). Vazia: gerada. | `""` | `App-Senha-2026` |
| `auth.existingSecret` | Secret já existente com as senhas (aceita `tpl`). O chart não cria Secret. | `""` | `banco-senhas` |
| `auth.existingSecretKeys` | Chaves das senhas no Secret existente, se não forem `sa-password` e `password`. | `{}` | `{sa-password: sa, password: app}` |
| `initdb.scripts` | Scripts `.sql` rodados pelo `sqlcmd`, como `sa`, em ordem alfabética, depois da criação do banco e do login. Criam o ConfigMap `<fullname>-initdb`, montado em `/mssql-server-setup-scripts.d`. O conteúdo passa por `tpl`. | `{}` | `{01-tabelas.sql: "USE app; CREATE TABLE ..."}` |
| `initdb.scriptsConfigMap` | ConfigMap já existente com os scripts (aceita `tpl`). Tem precedência sobre `initdb.scripts`. | `""` | `meus-scripts` |

As senhas informadas precisam seguir a política do SQL Server: pelo menos 8 caracteres de 3 das 4 classes (maiúsculas, minúsculas, dígitos e símbolos). O chart confere na renderização. As senhas geradas têm 24 caracteres e atendem à política.

### Pod e container

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `replicaCount` | `1`, ou `0` para parar o banco sem desinstalar. O render falha acima de 1. | `1` | `0` |
| `containerPort` | Porta em que o SQL Server escuta (`MSSQL_TCP_PORT`; porta nomeada `tds`). | `1433` | `14330` |
| `resources` | Requisições e limites de recursos do container. | `{requests: {cpu: 500m, memory: 2Gi}}` | `{limits: {memory: 4Gi}}` |
| `terminationGracePeriodSeconds` | Prazo para o desligamento (ver abaixo). | `60` | `120` |
| `podAnnotations` | Anotações dos pods (aceitam `tpl`). | `{}` | `{example.org/release: "{{ .Release.Name }}"}` |
| `podLabels` | Labels extras dos pods (aceitam `tpl`). Chaves iguais às de seleção, `version` e `managed-by` são ignoradas. | `{}` | `{team: geo}` |
| `startupProbe`, `livenessProbe`, `readinessProbe` | Probes do container (padrões abaixo). Os campos informados substituem os do padrão; outro handler (`tcpSocket`, `httpGet`, `grpc`) substitui o padrão inteiro; `enabled: false` desliga. | `{}` | `startupProbe: {failureThreshold: 120}` |

Probes padrão:

| Probe | Padrão |
| :-- | :-- |
| `startupProbe` | `tcpSocket` na porta `tds`, `periodSeconds: 5`, `timeoutSeconds: 5`, `failureThreshold: 60` (até 5 minutos) |
| `livenessProbe` | `tcpSocket` na porta `tds`, `periodSeconds: 10`, `timeoutSeconds: 5`, `failureThreshold: 6` |
| `readinessProbe` | `exec` do `sqlcmd` com `SELECT 1` como `sa`, `periodSeconds: 10`, `timeoutSeconds: 10`, `failureThreshold: 3` |

**Desligamento.** O entrypoint da imagem é um script bash que roda o `sqlservr` em segundo plano. Como PID 1 e sem tratar sinais, ele ignora o SIGTERM, e o container só pararia com o SIGKILL, ao fim do prazo. Por isso o chart tem um `preStop` que manda `SHUTDOWN` pelo `sqlcmd`: o SQL Server faz o checkpoint, fecha os bancos e o container termina em poucos segundos. O `SHUTDOWN` espera as instruções em andamento terminarem. Se elas passarem do prazo, o container recebe SIGKILL e o banco faz a recuperação na próxima subida.

### Segurança e ServiceAccount

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `podSecurityContext` | securityContext do pod. Combinado com os defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`. Os campos `runAsUser`, `runAsGroup` e `fsGroup` são removidos no OpenShift/OKD. | `{runAsUser: 10001, runAsGroup: 10001, fsGroup: 10001}` | `{runAsUser: 1000680000, runAsGroup: 0, fsGroup: 0}` |
| `securityContext` | securityContext do container. Combinado com os defaults `allowPrivilegeEscalation: false`, `capabilities: {drop: [ALL], add: [NET_BIND_SERVICE]}` e `readOnlyRootFilesystem: true` (ver [Filesystem somente leitura](#filesystem-somente-leitura)). Um `capabilities` informado substitui o do chart: mantenha o `NET_BIND_SERVICE`. | `{}` | `{runAsGroup: 0}` |
| `serviceAccount.create` | Cria uma ServiceAccount. | `true` | `false` |
| `serviceAccount.name` | Nome da ServiceAccount (se não criada pelo chart). | `""` | `banco` |
| `serviceAccount.annotations` | Anotações da ServiceAccount. | `{}` | `{example.org/role: database}` |
| `automountServiceAccountToken` | Monta o token da ServiceAccount no pod. O SQL Server não chama a API do Kubernetes. | `false` | `true` |

### Service

O chart cria dois Services: `<fullname>`, usado pelas aplicações, e `<fullname>-hl`, headless, exigido pelo StatefulSet. O protocolo do SQL Server (TDS) não é HTTP, então o chart não tem Ingress.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `service.type` | Tipo do Service principal (`ClusterIP`, `NodePort`, `LoadBalancer`). | `ClusterIP` | `NodePort` |
| `service.port` | Porta exposta. Encaminha para a porta `tds` do container. | `1433` | `1433` |
| `service.nodePort` | Porta fixa no nó (`NodePort`/`LoadBalancer`). | — | `31433` |
| `service.annotations`, `service.loadBalancerSourceRanges`, `service.externalTrafficPolicy`, `service.ipFamilyPolicy`... | Demais opções do Service da `common` (omitidas nos tipos que não as aceitam). | — | `loadBalancerSourceRanges: [10.0.0.0/8]` |

Para acessar do seu computador sem expor o Service, use `kubectl port-forward svc/<fullname> 1433:1433` e conecte em `127.0.0.1,1433`.

### Persistência

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `persistence.enabled` | Cria o PVC `data-<fullname>-0` pelo `volumeClaimTemplates` do StatefulSet. Desabilitado, os dados ficam num `emptyDir` e se perdem quando o pod é recriado. | `true` | `false` |
| `persistence.existingClaim` | PVC já existente (aceita `tpl`). Só vale com `enabled: true`. | `""` | `dados-banco` |
| `persistence.storageClass` | `""` usa a classe padrão do cluster; `"-"` gera `storageClassName: ""`. | `""` | `standard` |
| `persistence.accessModes` | Modos de acesso. | `[ReadWriteOnce]` | `[ReadWriteOncePod]` |
| `persistence.size` | Tamanho do PVC. | `8Gi` | `20Gi` |
| `persistence.annotations` | Anotações do PVC (aceitam `tpl`). | `{}` | `{example.org/backup: "false"}` |
| `persistence.emptyDir` | Opções do `emptyDir` quando desabilitado. | `{}` | `{sizeLimit: 4Gi}` |

O volume é montado em `/var/opt/mssql`, onde o SQL Server grava os bancos (`data`), o log de erros (`log`) e a chave mestra (`secrets`).

O `volumeClaimTemplates` de um StatefulSet é imutável. Mudar `storageClass`, `size`, `accessModes` ou `annotations` depois da instalação faz o `helm upgrade` falhar. Para mudar, desinstale, apague o PVC e instale de novo.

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
| `extraEnv` | Variáveis de ambiente extras (lista de EnvVar; aceita `valueFrom`). | `[]` | `[{name: MSSQL_ENABLE_HADR, value: "1"}]` |
| `extraEnvFrom` | Carrega todas as chaves de ConfigMaps/Secrets como variáveis. | `[]` | `[{configMapRef: {name: banco-env}}]` |
| `extraVolumes` | Volumes extras do pod. | `[]` | `[{name: backup, persistentVolumeClaim: {claimName: backup}}]` |
| `extraVolumeMounts` | Pontos de montagem extras no container. Um volume montado num dos [diretórios graváveis](#filesystem-somente-leitura) substitui o `emptyDir` do chart. | `[]` | `[{name: backup, mountPath: /var/opt/mssql/backup}]` |
| `extraInitContainers` | Init containers extras, com os defaults de securityContext do container. Com `restartPolicy: Always`, viram sidecars nativos (Kubernetes ≥ 1.29). | `[]` | `[{name: init, image: docker.io/library/busybox:1.38, command: [true]}]` |
| `extraContainers` | Containers extras no pod (sidecars). Imagens com USER root precisam de `securityContext.runAsUser` no item em Kubernetes puro. | `[]` | `[{name: sidecar, image: docker.io/library/busybox:1.38, command: [sleep, infinity]}]` |

### Filesystem somente leitura

O container roda com o filesystem da imagem somente leitura (`readOnlyRootFilesystem: true`, padrão da biblioteca `common`). O SQL Server só grava no volume de dados (`/var/opt/mssql`). Além dele, o chart monta um `emptyDir` em:

| Caminho | Conteúdo |
| :------ | :------- |
| `/tmp` | arquivos temporários de ferramentas e comandos rodados no pod (`kubectl exec`). O servidor não grava nada ali. |

Para trocar esse `emptyDir`, monte outro volume no mesmo caminho: o do chart é omitido.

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
helm install banco <nome-do-repositorio>/sqlserver -f tmp-values.yaml
```

Sidecars e init containers extras (`extraContainers`, `extraInitContainers`) também recebem `readOnlyRootFilesystem: true` por padrão: monte um volume em cada caminho em que eles gravam.

## Contribuições

Abra uma issue ou um pull request em <https://github.com/nds-cprm/helm-charts>.
