# Chart Helm do GeoNetwork

Este chart implanta o [GeoNetwork](https://geonetwork-opensource.org/) 3.10 no Kubernetes com a imagem [`ndscprm/geonetwork`](https://github.com/nds-cprm/geonetwork-oci) (Tomcat 8.5, porta 8080). O catálogo responde em `/geonetwork`.

## Pré-requisitos

* Helm 3.
* Kubernetes 1.23 ou mais recente. Testado no minikube (namespace com Pod Security `restricted`) e preparado para o OpenShift/OKD (SCC `restricted-v2`).
* `kubectl` (ou `oc`, no OpenShift) configurado para o cluster.
* Memória: a imagem usa `JAVA_OPTS` com `-Xms2048m -Xmx2048m`. Reserve pelo menos 2,5 GiB para o pod (`resources`) ou reduza o heap com `extraEnv` (ver [Memória](#memória)).
* Opcional: um PostgreSQL (ou PostGIS) externo. Sem ele, o GeoNetwork usa o H2 embutido.

O container roda como não-root (`runAsNonRoot`, sem escalação de privilégio, sem capabilities, seccomp `RuntimeDefault`). A imagem roda como `1000:0` e funciona com o UID aleatório que o OpenShift atribui, sempre com o grupo 0. No OpenShift/OKD, `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions` são removidos automaticamente (ver `global.openshift.adaptSecurityContext`).

## Instalação

```bash
helm repo add <nome-do-repositorio> https://nds-cprm.github.io/helm-charts/
helm repo update
helm install my-geonetwork <nome-do-repositorio>/geonetwork
```

A partir de uma cópia deste repositório:

```bash
helm dependency build charts/geonetwork
helm install my-geonetwork charts/geonetwork
```

Para mudar a configuração, passe um arquivo de values com `-f` (vale também no `helm upgrade`):

```bash
helm upgrade --install my-geonetwork <nome-do-repositorio>/geonetwork -f my-values.yaml
```

Para testar a instalação (um pod consulta `/geonetwork/srv/eng/info?type=site` pelo Service, o mesmo endpoint do script `healthcheck` da imagem):

```bash
helm test my-geonetwork
```

Para desinstalar:

```bash
helm uninstall my-geonetwork
```

Os PVCs criados pelo chart têm `keep: true` por padrão e continuam no namespace depois do `helm uninstall`. Apague-os com `kubectl delete pvc` se não precisar mais dos dados.

## Configuração

### Validação dos values

O chart traz um `values.schema.json`, que o Helm aplica no `install`, no `upgrade`, no `template` e no `lint`. Ele recusa, antes de criar qualquer recurso:

* a falta de `image.repository`, `containerPort`, `service.port` ou `persistence.<v>.mountPath`, e tipos ou valores inválidos (por exemplo `service.type: Foo`, `extraEnv` como mapa em vez de lista, `image.tag: 3.10` sem aspas, que o YAML lê como o número `3.1`, `persistence.data.size: 5GB` ou `mountPath` relativo);
* `replicaCount` maior que 1, e `strategy.type: Recreate` com `strategy.rollingUpdate`;
* com `database.enabled: true`, `type` diferente de `postgres`/`postgis` e `host`, `port`, `name` ou `username` vazios;
* securityContext que a SCC `restricted-v2` do OpenShift/OKD (e o Pod Security `restricted`) barraria, no pod, no container e nos `extraInitContainers`/`extraContainers`: `privileged: true`, `allowPrivilegeEscalation: true`, `runAsNonRoot: false`, `runAsUser: 0`, capabilities adicionadas além de `NET_BIND_SERVICE` e seccomp diferente de `RuntimeDefault` ou `Localhost`.

Chaves que o schema não conhece são aceitas, com duas exceções vindas da 0.2.x, que o chart recusa com uma mensagem própria: `pvc` (substituído por `persistence`; ignorado, faria o `helm upgrade` apagar os PVCs antigos) e `autoscaling.enabled: true` (removido). A falta de senha do banco (`database.password` ou `database.existingSecret`) também é recusada pelo chart.

```
Error: values don't meet the specifications of the schema(s) in the following chart(s):
geonetwork:
- database: Must validate "then" as "if" was valid
- database.host: String length must be greater than or equal to 1
```

Os parâmetros estão agrupados por assunto. A coluna "Exemplo" usa a forma compacta do YAML (`{chave: valor}` para mapas e `[...]` para listas), que pode ser escrita assim no arquivo de values ou expandida em várias linhas. Nas linhas que agrupam vários parâmetros, o exemplo mostra o nome do parâmetro usado. O `values.yaml` traz outros exemplos comentados.

### Globais

Valem para todas as imagens e todos os pods do chart, inclusive o do `helm test`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `global.openshift.adaptSecurityContext` | `auto`, `force` ou `disabled`. Em OpenShift/OKD, remove `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions`, que a SCC atribui. | `auto` | `force` |
| `global.imageRegistry` | Substitui o registry de todas as imagens do chart, inclusive o busybox do `helm test` (mirror, proxy cache, registry interno). Não altera `extraContainers`/`extraInitContainers`. | `""` | `harbor.example.org/dockerhub` |
| `global.imagePullSecrets` | Segredos de pull somados a `imagePullSecrets` (sem repetir), em todos os pods do chart, inclusive o do `helm test`. Nomes ou objetos `{name}`. | `[]` | `[mirror-cred]` |

### Imagem e nomes

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `image.repository` | O repositório da imagem do GeoNetwork. | `ndscprm/geonetwork` | `harbor.example.org/ndscprm/geonetwork` |
| `image.pullPolicy` | A política de pull da imagem (`IfNotPresent`, `Always`, `Never`). | `IfNotPresent` | `Always` |
| `image.tag` | Tag da imagem (em branco usa o `appVersion` do chart). | `""` | `"3.10.2"` |
| `imagePullSecrets` | Lista de segredos para pull de imagens de um registro privado. | `[]` | `[{name: registry-cred}]` |
| `nameOverride` | Nome para sobrescrever o nome padrão do chart. | `""` | `catalogo` |
| `fullnameOverride` | Nome completo para sobrescrever o nome gerado para os recursos. | `""` | `geonetwork-principal` |

### Pod e container

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `replicaCount` | Número de réplicas: `0` ou `1` (o render falha acima disso; ver [Escala e disponibilidade](#escala-e-disponibilidade)). | `1` | `0` |
| `strategy` | Estratégia do Deployment. Vazio: `Recreate` quando `persistence.data` ou `persistence.index` estão habilitados; sem PVC, `RollingUpdate`. | `{}` | `{type: RollingUpdate}` |
| `containerPort` | Porta em que o Tomcat escuta no container (porta nomeada `http`). | `8080` | `8080` |
| `resources` | Requisições e limites de recursos do container. | `{}` | `{requests: {cpu: 500m, memory: 2560Mi}, limits: {memory: 3Gi}}` |
| `podAnnotations` | Anotações dos pods (aceitam `tpl`). | `{}` | `{example.org/release: "{{ .Release.Name }}"}` |
| `podLabels` | Labels extras dos pods (aceitam `tpl`). Os pods já recebem `app.kubernetes.io/name`, `instance`, `version` e `managed-by`; chaves iguais a essas são ignoradas, para o Deployment continuar achando os pods. | `{}` | `{team: geo}` |
| `startupProbe`, `livenessProbe`, `readinessProbe` | Probes do container (padrões em [Probes](#probes)). Os campos informados substituem os do padrão; `httpGet` é combinado com o padrão (só `httpGet.path` mantém a porta); outro handler (`tcpSocket`, `exec`, `grpc`) substitui o padrão inteiro; `enabled: false` desliga. | `{}` | `startupProbe: {failureThreshold: 90}` |

#### Probes

| Probe | Padrão | Por quê |
| :-- | :-- | :-- |
| `startupProbe` | `httpGet` em `/geonetwork/images/logos/favicon.png` (porta `http`), `periodSeconds: 10`, `timeoutSeconds: 5`, `failureThreshold: 60` | Dá até 10 minutos para o primeiro início (com banco externo, o GeoNetwork cria as tabelas). Enquanto ela não passa, a liveness não roda. |
| `livenessProbe` | o mesmo `httpGet`, `periodSeconds: 10`, `timeoutSeconds: 5`, `failureThreshold: 3` | Arquivo estático: responde enquanto o Tomcat e a webapp estão de pé, sem consultar o banco (um banco fora do ar não reinicia o pod) e sem criar sessão HTTP a cada chamada, como fariam `catalog.search` e `info?type=site`. |
| `readinessProbe` | `exec` do script `healthcheck` da imagem, `periodSeconds: 15`, `timeoutSeconds: 10`, `failureThreshold: 3` | Só passa quando o GeoNetwork iniciou e o banco responde. O script confere o corpo de `srv/eng/info?type=site`, que devolve 200 com página de erro quando a aplicação falhou ao iniciar. Sem ela, o pod recebia tráfego antes de o catálogo subir. |

O script `healthcheck` existe nas imagens publicadas a partir de dezembro de 2026. Com uma imagem anterior, troque a readiness por `httpGet`:

```yaml
readinessProbe:
  httpGet:
    path: /geonetwork/srv/eng/info?type=site
    port: http
```

### Segurança e ServiceAccount

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `podSecurityContext` | securityContext do pod. Combinado com os defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`. | `{}` | `{fsGroup: 0}` |
| `securityContext` | securityContext do container. Combinado com os defaults `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]` e `readOnlyRootFilesystem: true` (ver [Filesystem somente leitura](#filesystem-somente-leitura)). | `{}` | `{runAsGroup: 0}` |
| `serviceAccount.create` | Indica se uma ServiceAccount deve ser criada. | `true` | `false` |
| `serviceAccount.name` | Nome da ServiceAccount a ser usada (se não criada automaticamente). | `""` | `geonetwork` |
| `serviceAccount.annotations` | Anotações da ServiceAccount. | `{}` | `{example.org/role: catalog}` |
| `automountServiceAccountToken` | Monta o token da ServiceAccount no pod. O GeoNetwork não chama a API do Kubernetes. | `false` | `true` |

### Service

Opções sem valor padrão (—) só aparecem no manifesto quando informadas, e só nos tipos de Service que as aceitam.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `service.type` | Tipo do serviço Kubernetes para expor o GeoNetwork (`ClusterIP`, `LoadBalancer`, `NodePort`). | `ClusterIP` | `LoadBalancer` |
| `service.port` | Porta exposta pelo Service. Encaminha para a porta `http` do container (`containerPort`), então pode ser `80`. | `8080` | `80` |
| `service.sessionAffinity`, `service.sessionAffinityConfig` | Afinidade de sessão (`ClientIP`). | — | `sessionAffinity: ClientIP` |
| `service.externalTrafficPolicy` | `Cluster` ou `Local` (preserva o IP do cliente). Só em `NodePort`/`LoadBalancer`. | — | `Local` |
| `service.loadBalancerClass`, `service.loadBalancerSourceRanges`, `service.allocateLoadBalancerNodePorts`, `service.loadBalancerIP` | Opções de `LoadBalancer` (omitidas nos outros tipos). | — | `loadBalancerSourceRanges: [10.0.0.0/8]` |
| `service.clusterIP`, `service.internalTrafficPolicy`, `service.ipFamilyPolicy`, `service.ipFamilies` | Opções gerais do Service. | — | `ipFamilyPolicy: PreferDualStack` |

### Ingress

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `ingress.enabled` | Cria um Ingress. | `false` | `true` |
| `ingress.className` | Classe do Ingress (`openshift-default` no OpenShift). | `""` | `nginx` |
| `ingress.annotations` | Anotações do Ingress. | `{}` | `{nginx.ingress.kubernetes.io/proxy-body-size: 50m}` |
| `ingress.hosts` | Hosts e caminhos. O catálogo responde em `/geonetwork`. | `[{host: chart-example.local, paths: [{path: /, pathType: ImplementationSpecific}]}]` | `[{host: catalogo.example.org, paths: [{path: /geonetwork, pathType: Prefix}]}]` |
| `ingress.tls` | Configurações de TLS. | `[]` | `[{secretName: catalogo-tls, hosts: [catalogo.example.org]}]` |

### Persistência

Dois volumes, com o mesmo contrato de values (`persistence.data` e `persistence.index`):

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `persistence.<v>.enabled` | Cria um PVC (`<fullname>-data` ou `<fullname>-index`). Desabilitado, o diretório é um `emptyDir`, perdido quando o pod é recriado. | `false` | `true` |
| `persistence.<v>.mountPath` | Diretório no container. Vira `GEONETWORK_DATA_DIR` (data) ou `GEONETWORK_LUCENE_DIR` (index). | `/srv/geonetwork/data`, `/srv/geonetwork/index` | `/dados/geonetwork` |
| `persistence.<v>.existingClaim` | PVC já existente (aceita `tpl`). Só vale com `enabled: true`; o chart não cria PVC. | `""` | `geonetwork-dados` |
| `persistence.<v>.storageClass` | `""` usa a classe padrão do cluster; `"-"` gera `storageClassName: ""` (só liga a PVs pré-criados). | `""` | `"-"` |
| `persistence.<v>.accessModes` | Modos de acesso. | `[ReadWriteOnce]` | `[ReadWriteMany]` |
| `persistence.<v>.size` | Tamanho do PVC. | `200Mi`, `100Mi` | `5Gi` |
| `persistence.<v>.volumeName` | Liga o PVC a um PV específico. | `""` | `geonetwork-data-pv` |
| `persistence.<v>.annotations`, `persistence.<v>.labels` | Anotações e labels do PVC (aceitam `tpl`). | `{}` | `annotations: {example.org/backup: "true"}` |
| `persistence.<v>.keep` | Mantém o PVC no `helm uninstall` (`helm.sh/resource-policy: keep`). | `true` | `false` |
| `persistence.<v>.emptyDir` | Opções do `emptyDir` quando desabilitado. | `{}` | `{sizeLimit: 1Gi}` |

Com UID arbitrário (OpenShift), o volume precisa ser gravável pelo grupo 0. A imagem grava com `umask 0007` e grupo 0, então os arquivos continuam acessíveis quando o UID muda.

### Banco de dados

Sem `database.enabled`, o GeoNetwork usa o H2 embutido, gravado no diretório de dados. Com um PostgreSQL ou PostGIS externo, a senha fica num Secret: o `<fullname>-db`, criado pelo chart a partir de `database.password`, ou um Secret já existente (`database.existingSecret`). Os outros campos vão para o ConfigMap `<fullname>-config`. Mudanças no ConfigMap ou no Secret criado pelo chart reiniciam os pods; mudanças num `existingSecret`, não.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `database.enabled` | Usa um banco externo. | `false` | `true` |
| `database.type` | `postgres` ou `postgis`. | `postgres` | `postgis` |
| `database.host`, `database.port`, `database.name`, `database.username` | Conexão. Todos obrigatórios com `database.enabled` (o render falha sem eles: uma variável vazia anularia o padrão da imagem). | `""`, `"5432"`, `""`, `""` | `host: postgres.banco.svc` |
| `database.password` | Senha (Secret criado pelo chart). Obrigatória sem `existingSecret`. | `""` | `troque-me` |
| `database.existingSecret` | Secret já existente com a senha (aceita `tpl`). O chart não cria Secret. | `""` | `geonetwork-db` |
| `database.existingSecretKeys.password` | Chave da senha no Secret existente. | `password` | `db-password` |

```yaml
database:
  enabled: true
  type: postgis
  host: postgres.banco.svc
  name: geonetwork
  username: geonetwork
  existingSecret: geonetwork-db
  existingSecretKeys:
    password: db-password
```

### Escala e disponibilidade

O GeoNetwork 3.10 roda com uma réplica só. O índice Lucene e as tarefas agendadas (harvesters, por exemplo) ficam em cada pod: mesmo com banco externo e volumes `ReadWriteMany`, várias réplicas ficariam com índices diferentes ou disputariam o lock do índice. Por isso o chart não tem HorizontalPodAutoscaler (o `autoscaling.*` da 0.2.x foi removido) e o render falha com `replicaCount` maior que 1.

Com PVC, o Deployment usa `strategy: Recreate`: o pod antigo para antes de o novo subir. Um PVC `ReadWriteOnce` não monta em dois nós ao mesmo tempo, e o índice e o H2 ficam com lock do pod antigo, então um `RollingUpdate` travaria. A atualização tem uma parada curta, até a readiness do pod novo passar.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `pdb.enabled` | Cria um PodDisruptionBudget. Com uma réplica, não evita a parada do catálogo no drain de um nó; serve para políticas do cluster que exigem PDB. | `false` | `true` |
| `pdb.minAvailable` / `pdb.maxUnavailable` | Informe só um (número ou porcentagem). Sem nenhum, usa `maxUnavailable: 1`. `minAvailable` >= `replicaCount` é recusado, porque bloquearia o drain de nós. | `""` | `maxUnavailable: 1` |
| `pdb.unhealthyPodEvictionPolicy` | `IfHealthyBudget` ou `AlwaysAllow`. | — | `AlwaysAllow` |

### Agendamento

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `nodeSelector` | Seletor de nós para restringir em quais nós os pods podem ser agendados. | `{}` | `{kubernetes.io/os: linux}` |
| `tolerations` | Tolerâncias para permitir que os pods sejam agendados em nós com taints específicos. | `[]` | `[{key: dedicated, operator: Exists}]` |
| `affinity` | Regras de afinidade e anti-afinidade para controlar o agendamento de pods. | `{}` | `{nodeAffinity: {requiredDuringSchedulingIgnoredDuringExecution: …}}` |

### Extras do pod

Todos aceitam templates, por exemplo `name: "{{ .Release.Name }}-secrets"`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `extraHosts` | Entradas extras no `/etc/hosts` do pod (`hostAliases`). | `[]` | `[{ip: 10.0.0.5, hostnames: [db.local]}]` |
| `extraEnv` | Variáveis de ambiente extras (lista de EnvVar; aceita `valueFrom` com `configMapKeyRef`/`secretKeyRef`). | `[]` | `[{name: TZ, value: America/Sao_Paulo}]` |
| `extraEnvFrom` | Carrega todas as chaves de ConfigMaps/Secrets como variáveis (`configMapRef`/`secretRef`, `prefix` opcional). | `[]` | `[{configMapRef: {name: geonetwork-env}}]` |
| `extraVolumes` | Volumes extras do pod. | `[]` | `[{name: tomcat-temp, emptyDir: {sizeLimit: 2Gi}}]` |
| `extraVolumeMounts` | Pontos de montagem extras no container, para os volumes de `extraVolumes`. Um volume montado num dos [diretórios graváveis](#filesystem-somente-leitura) substitui o `emptyDir` do chart. | `[]` | `[{name: tomcat-temp, mountPath: /usr/local/tomcat/temp}]` |
| `extraInitContainers` | Init containers extras. Cada item recebe os defaults de securityContext do container. Com `restartPolicy: Always`, vira sidecar nativo (Kubernetes ≥ 1.29). | `[]` | `[{name: init, image: docker.io/library/busybox:1.38, command: [true]}]` |
| `extraContainers` | Containers extras no pod (sidecars), com os mesmos defaults de securityContext. Imagens com USER root precisam de `securityContext.runAsUser` no item em Kubernetes puro. | `[]` | `[{name: log-shipper, image: docker.io/fluent/fluent-bit:4.0.3}]` |

### Memória

A imagem define `JAVA_OPTS="-server -Djava.awt.headless=true -Xms2048m -Xmx2048m -XX:NewRatio=2 -XX:SurvivorRatio=10"`. Com um limite de memória menor que o heap mais a memória fora dele, o container é encerrado (OOMKilled). Ajuste os dois juntos:

```yaml
extraEnv:
  - name: JAVA_OPTS
    value: "-server -Djava.awt.headless=true -Xms512m -Xmx1g"
resources:
  requests:
    memory: 1536Mi
  limits:
    memory: 2Gi
```

### Filesystem somente leitura

Desde a 1.1.0, o container roda com o filesystem da imagem somente leitura (`readOnlyRootFilesystem: true`, padrão da biblioteca `common`). Além dos diretórios de dados e do índice, a imagem grava nos caminhos abaixo, e o chart monta um `emptyDir` em cada um:

| Caminho | Conteúdo |
| :------ | :------- |
| `/tmp` | `passwd`/`group` do nss_wrapper (UID arbitrário), `hsperfdata` da JVM e `geonetwork.log` |
| `/usr/local/tomcat/temp` | caches do GeoNetwork (ehcache) e do GeoTools |
| `/usr/local/tomcat/work` | JSPs compiladas pelo Tomcat |

Para trocar um desses `emptyDir` (por exemplo, para limitar o tamanho dos caches), monte outro volume no mesmo caminho: o do chart é omitido.

```yaml
# tomcat-temp-values.yaml
extraVolumes:
  - name: tomcat-temp
    emptyDir:
      sizeLimit: 2Gi
extraVolumeMounts:
  - name: tomcat-temp
    mountPath: /usr/local/tomcat/temp
```

```bash
helm install my-geonetwork <nome-do-repositorio>/geonetwork -f tomcat-temp-values.yaml
```

Values da 1.0.0 que já montavam esses caminhos continuam valendo. Sidecars e init containers extras (`extraContainers`, `extraInitContainers`) também recebem `readOnlyRootFilesystem: true` por padrão: monte um volume em cada caminho em que eles gravam.

## Atualização a partir da 0.2.x

A 1.0.0 passou a usar a biblioteca `common` e tem mudanças incompatíveis:

* **Persistência:** `pvc.data` e `pvc.index` viraram `persistence.data` e `persistence.index`. `storage.className` virou `storageClass`, `storage.size` virou `size`, `storage.accessModes` virou `accessModes` e `storage.mountPath` virou `mountPath`. O nome dos PVCs não mudou. Na 0.2.x, `className: ""` gerava `storageClassName: ""`; na 1.0.0, `storageClass: ""` usa a classe padrão do cluster. **Para um release existente, use `storageClass: "-"`**: o campo é imutável, e sem isso o `helm upgrade` falha.
* **Diretórios sempre montados:** com `enabled: false`, os diretórios de dados e do índice agora são `emptyDir`, e `GEONETWORK_DATA_DIR`/`GEONETWORK_LUCENE_DIR` são sempre definidos.
* **Banco:** o Secret `<fullname>-db` guarda só a senha (chave `password`); host, porta, banco e usuário foram para o ConfigMap. Novos values `database.existingSecret` e `database.existingSecretKeys`.
* **Porta:** a porta do container e do Service se chama `http` (antes `tcp-<porta>`), e o Service encaminha pelo nome. Novo value `containerPort`.
* **securityContext não-root** por padrão e `automountServiceAccountToken: false`.
* **Uma réplica só:** `autoscaling` foi removido e `replicaCount` aceita só 0 ou 1. Com PVC, o Deployment usa `strategy: Recreate`.
* **Validação:** values com `pvc` ou `autoscaling.enabled: true` são recusados (ver [Validação dos values](#validação-dos-values)), para um values da 0.2.x esquecido não fazer o upgrade apagar os PVCs. Com `database.enabled`, `database.type` só aceita `postgres` ou `postgis`: o `type: ""` do values padrão da 0.2.x é recusado (na 1.0.0, o padrão é `postgres`).

Exemplo de values da 0.2.x convertido:

```yaml
# 0.2.x
pvc:
  data:
    enabled: true
    volumeName: geonetwork-data
    storage: {className: "", size: 5Gi, accessModes: [ReadWriteOnce]}
# 1.0.0
persistence:
  data:
    enabled: true
    volumeName: geonetwork-data
    storageClass: "-"
    size: 5Gi
    accessModes: [ReadWriteOnce]
```

## Acesso

Dentro do cluster, o GeoNetwork responde no Service `<release>-geonetwork`, na porta de `service.port` (padrão `8080`), em `/geonetwork`. Com o Ingress habilitado, use os hosts de `ingress.hosts`. As instruções exatas aparecem no fim do `helm install` (e em `helm get notes <release>`). O primeiro início leva cerca de um minuto.

## Contribuições

Abra uma issue ou um pull request em <https://github.com/nds-cprm/helm-charts>.
