# Chart Helm do Apache ActiveMQ Classic

Este chart implanta um broker [Apache ActiveMQ® Classic](https://activemq.apache.org/components/classic/) com a imagem [`docker.io/ndscprm/activemq-classic`](https://hub.docker.com/r/ndscprm/activemq-classic). Ela é a imagem oficial `apache/activemq-classic` com o driver JDBC do PostgreSQL ([nds-cprm/activemq-classic-oci](https://github.com/nds-cprm/activemq-classic-oci)). O chart também é usado como subchart do `geoserver`, para o sincronismo do GeoServer em cluster.

O Service expõe o console web (porta `http`, 8161) e o OpenWire (porta `openwire`, 61616), que é o protocolo JMS do ActiveMQ. A imagem também escuta em AMQP (5672), STOMP (61613), MQTT (1883) e WebSocket (61614), mas essas portas não entram no Service.

## Pré-requisitos

* Helm 3.
* Kubernetes 1.23 ou mais recente. Testado no minikube (namespace com Pod Security `restricted`) e preparado para o OpenShift/OKD (SCC `restricted-v2`).
* Um StorageClass padrão no cluster, ou `persistence.storageClass`/`persistence.existingClaim` (ou `persistence.enabled: false`, sem persistência).

O container roda como não-root (`runAsNonRoot`, sem escalação de privilégio, sem capabilities, seccomp `RuntimeDefault`), com o filesystem da imagem somente leitura.

* **UID.** A imagem não declara `USER` e, sozinha, rodaria como root. O Kubernetes não aceita `runAsNonRoot` sem saber o UID, então os values padrão trazem `podSecurityContext.runAsUser: 1000`, `runAsGroup: 0` e `fsGroup: 0`. Os diretórios de dados da imagem são graváveis pelo grupo 0, e o `fsGroup: 0` deixa o PVC gravável.
* **OpenShift/OKD.** Esses campos são removidos automaticamente (ver `global.openshift.adaptSecurityContext`), e a SCC atribui o UID. Fora do cluster, com `helm template` ou Argo CD, use `global.openshift.adaptSecurityContext: force`.
* **UID arbitrário.** A imagem funciona com qualquer UID e grupo 0.

## Instalação

```bash
helm repo add <nome-do-repositorio> https://nds-cprm.github.io/helm-charts/
helm repo update
helm install broker <nome-do-repositorio>/activemq-classic
```

A partir de uma cópia deste repositório:

```bash
helm dependency build charts/activemq-classic
helm install broker charts/activemq-classic
```

Para mudar a configuração, passe um arquivo de values com `-f` (vale também no `helm upgrade`):

```bash
helm upgrade --install broker <nome-do-repositorio>/activemq-classic -f my-values.yaml
```

Para testar a instalação (um pod abre uma conexão TCP com a porta OpenWire do Service):

```bash
helm test broker
```

Para desinstalar:

```bash
helm uninstall broker
kubectl delete pvc data-broker-activemq-classic-0   # dados do broker
```

O `helm uninstall` não apaga o PVC do StatefulSet.

## Credenciais

O entrypoint da imagem aplica as credenciais na configuração do broker a cada início. As senhas ficam no Secret `<fullname>` (chaves `web-password`, `connection-password` e `jmx-password`), e só entram nele as dos usuários informados.

| Acesso | Usuário (`auth.<acesso>.username`) | Sem usuário |
| :-- | :-- | :-- |
| Console web (`web`) | `admin` | `admin`/`admin`, o padrão da imagem (não recomendado) |
| Clientes: OpenWire, AMQP, STOMP, MQTT, WS (`connection`) | vazio | sem autenticação |
| JMX remoto (`jmx`) | vazio | só conexões JMX locais |

* **Senha vazia** é gerada na instalação e mantida nos upgrades. A geração depende de `lookup` no cluster: com `helm template` ou Argo CD, informe as senhas ou use `auth.existingSecret`.
* **Caracteres:** o entrypoint aplica as senhas com `sed s/.../.../`, então `/`, `&`, `\` e espaços quebram a configuração. O schema recusa esses caracteres nos values; numa senha vinda de `existingSecret`, evite-os também.
* **Usuário do console diferente de `admin`:** o entrypoint troca o usuário só no `users.properties`, e o `groups.properties` continuaria dando o papel `admins` ao `admin` (o usuário novo autenticaria e receberia 403). O init container `copy-conf` do chart corrige o `groups.properties`.
* **GeoServer em cluster:** o geoserver conecta no OpenWire sem usuário. Com `auth.connection.username`, ele precisaria das credenciais no `brokerURL`.

Para ler a senha do console:

```bash
kubectl get secret broker-activemq-classic -o jsonpath="{.data.web-password}" | base64 -d; echo
```

Com um Secret já existente:

```yaml
auth:
  existingSecret: activemq-credenciais
  existingSecretKeys:
    web-password: console   # se a chave não for web-password
  connection:
    username: jms           # senha na chave connection-password do Secret
```

## Configuração

### Validação dos values

O chart traz um `values.schema.json`, que o Helm aplica no `install`, no `upgrade`, no `template` e no `lint`. Ele recusa, antes de criar qualquer recurso:

* a falta de `image.repository`, `service.port` ou `service.openwirePort`, e tipos ou valores inválidos (por exemplo `image.tag: 6` sem aspas, `persistence.size: 5GB`, `extraEnv` como mapa, `service.type: Foo`);
* `replicaCount` maior que 1;
* senhas com `/`, `&`, `\` ou espaços;
* securityContext que a SCC `restricted-v2` do OpenShift/OKD (e o Pod Security `restricted`) barraria, no pod, no container e nos `extraInitContainers`/`extraContainers`: `privileged: true`, `allowPrivilegeEscalation: true`, `runAsNonRoot: false`, `runAsUser: 0`, capabilities adicionadas além de `NET_BIND_SERVICE` e seccomp diferente de `RuntimeDefault` ou `Localhost`.

Chaves que o schema não conhece são aceitas (uso como subchart). Os values da 0.1.x (`config.*`, `autoscaling.enabled: true`) são recusados na renderização, com uma mensagem que aponta a [atualização](#atualização-a-partir-da-01x).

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
| `image.repository` | Repositório da imagem. | `docker.io/ndscprm/activemq-classic` | `registry.example.org/activemq-classic` |
| `image.pullPolicy` | Política de pull (`IfNotPresent`, `Always`, `Never`). | `IfNotPresent` | `Always` |
| `image.tag` | Tag da imagem (em branco usa o `appVersion` do chart). Sempre entre aspas. | `""` (`6.1.2`) | `"6.1.2"` |
| `imagePullSecrets` | Segredos para pull de um registro privado. | `[]` | `[{name: registry-cred}]` |
| `nameOverride` | Substitui o nome do chart nos recursos. | `""` | `broker` |
| `fullnameOverride` | Substitui o nome completo dos recursos. | `""` | `geoserver-activemq` |

### Credenciais

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `auth.web.username`, `auth.web.password` | Console web. Usuário vazio: `admin`/`admin` da imagem. | `admin`, `""` (gerada) | `{username: console}` |
| `auth.connection.username`, `auth.connection.password` | Clientes (OpenWire, AMQP, STOMP, MQTT, WS). Usuário vazio: sem autenticação. | `""`, `""` | `{username: jms}` |
| `auth.jmx.username`, `auth.jmx.password` | JMX remoto. Usuário vazio: só conexões locais. | `""`, `""` | `{username: jmx}` |
| `auth.existingSecret` | Secret já existente com as senhas (aceita `tpl`); o chart não cria nenhum. | `""` | `activemq-credenciais` |
| `auth.existingSecretKeys` | Chaves do Secret existente, se não forem `web-password`, `connection-password` e `jmx-password`. | `{}` | `{web-password: console}` |

### Pod e container

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `replicaCount` | `1`, ou `0` para parar o broker sem desinstalar. Mais de uma réplica seriam brokers independentes atrás do mesmo Service (produtor e consumidor poderiam cair em brokers diferentes), por isso o chart recusa. | `1` | `0` |
| `heapOptions` | Opções de memória da JVM (`ACTIVEMQ_OPTS_MEMORY`). Vazio: `-Xms64M -Xmx1G`, o padrão da imagem. | `""` | `"-Xms256M -Xmx512M"` |
| `resources` | Requisições e limites de recursos do container. Com limite de memória, deixe espaço além do heap. | `{requests: {cpu: 100m, memory: 512Mi}}` | `{limits: {memory: 1536Mi}}` |
| `terminationGracePeriodSeconds` | Prazo para o desligamento (o broker fecha o KahaDB ao receber SIGTERM). | `60` | `120` |
| `podAnnotations` | Anotações dos pods (aceitam `tpl`). | `{}` | `{example.org/release: "{{ .Release.Name }}"}` |
| `podLabels` | Labels extras dos pods (aceitam `tpl`). Chaves iguais às de seleção, `version` e `managed-by` são ignoradas. | `{}` | `{team: geo}` |
| `startupProbe`, `livenessProbe`, `readinessProbe` | Probes do container. Padrão das três: conexão TCP na porta `openwire`. Os campos informados substituem os do padrão; outro handler substitui o padrão inteiro; `enabled: false` desliga. | `{}` | `startupProbe: {failureThreshold: 120}` |

| Probe | Padrão |
| :-- | :-- |
| `startupProbe` | `periodSeconds: 5`, `failureThreshold: 60` (até 5 minutos) |
| `livenessProbe` | `periodSeconds: 10`, `failureThreshold: 6` |
| `readinessProbe` | `periodSeconds: 10`, `failureThreshold: 3` |

As probes não usam o console web, que pede senha (401), nem o `bin/activemq status`, que abriria uma JVM a cada execução.

As portas do container são fixas na configuração da imagem: 8161 no `conf/jetty.xml` e 61616 no `conf/activemq.xml`. Para expor outra porta, use `service.port` e `service.openwirePort`.

### Segurança e ServiceAccount

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `podSecurityContext` | securityContext do pod. Combinado com os defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`. Os campos `runAsUser`, `runAsGroup` e `fsGroup` são removidos no OpenShift/OKD. | `{runAsUser: 1000, runAsGroup: 0, fsGroup: 0}` | `{runAsUser: 1000680000, runAsGroup: 0, fsGroup: 0}` |
| `securityContext` | securityContext do container (vale também para o init container `copy-conf`). Combinado com os defaults `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]` e `readOnlyRootFilesystem: true` (ver [Filesystem somente leitura](#filesystem-somente-leitura)). | `{}` | `{runAsGroup: 0}` |
| `serviceAccount.create` | Cria uma ServiceAccount. | `true` | `false` |
| `serviceAccount.name` | Nome da ServiceAccount (se não criada pelo chart). | `""` | `broker` |
| `serviceAccount.annotations` | Anotações da ServiceAccount. | `{}` | `{example.org/role: broker}` |
| `automountServiceAccountToken` | Monta o token da ServiceAccount no pod. O ActiveMQ não chama a API do Kubernetes. | `false` | `true` |

### Service e Ingress

O chart cria dois Services com as mesmas portas: `<fullname>`, usado pelos clientes, e `<fullname>-hl`, headless.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `service.type` | Tipo do Service principal (`ClusterIP`, `NodePort`, `LoadBalancer`). | `ClusterIP` | `NodePort` |
| `service.port` | Porta do console web no Service (encaminha para a porta `http`). | `8161` | `80` |
| `service.openwirePort` | Porta OpenWire no Service (encaminha para a porta `openwire`). | `61616` | `61616` |
| `service.nodePorts.http`, `service.nodePorts.openwire` | Porta fixa no nó (`NodePort`/`LoadBalancer`). Vazio: atribuída pelo cluster. | `""` | `31616` |
| `service.annotations`, `service.loadBalancerSourceRanges`, `service.externalTrafficPolicy`, `service.ipFamilyPolicy`... | Demais opções do Service da `common` (omitidas nos tipos que não as aceitam). | — | `loadBalancerSourceRanges: [10.0.0.0/8]` |
| `ingress.enabled` | Cria um Ingress para o console web. | `false` | `true` |
| `ingress.className` | Classe do Ingress (`openshift-default` no OpenShift/OKD). | `""` | `nginx` |
| `ingress.annotations` | Anotações do Ingress (aceitam `tpl`). | `{}` | `{cert-manager.io/cluster-issuer: letsencrypt}` |
| `ingress.hosts` | Hosts e paths (o host aceita `tpl`). Host sem `paths` e path sem `path` usam `/`. | `[{host: chart-example.local, paths: [{path: /, pathType: ImplementationSpecific}]}]` | `[{host: activemq.example.org, paths: [{path: /admin, pathType: Prefix}]}]` |
| `ingress.tls` | TLS do Ingress (`secretName` aceita `tpl`). | `[]` | `[{secretName: activemq-tls, hosts: [activemq.example.org]}]` |

O console fica em `/admin/`. O Ingress só leva ao console: o OpenWire é TCP e não passa por um Ingress HTTP.

### Persistência

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `persistence.enabled` | Cria o PVC `data-<fullname>-0` pelo `volumeClaimTemplates` do StatefulSet. Desabilitado, os dados ficam num `emptyDir` e se perdem quando o pod é recriado. | `true` | `false` |
| `persistence.existingClaim` | PVC já existente (aceita `tpl`). Só vale com `enabled: true`. | `""` | `dados-broker` |
| `persistence.storageClass` | `""` usa a classe padrão do cluster; `"-"` gera `storageClassName: ""`. | `""` | `standard` |
| `persistence.accessModes` | Modos de acesso. | `[ReadWriteOnce]` | `[ReadWriteOncePod]` |
| `persistence.size` | Tamanho do PVC. | `8Gi` | `20Gi` |
| `persistence.annotations` | Anotações do PVC (aceitam `tpl`). | `{}` | `{example.org/backup: "true"}` |
| `persistence.emptyDir` | Opções do `emptyDir` quando desabilitado. | `{}` | `{sizeLimit: 2Gi}` |

O volume é montado em `/opt/apache-activemq/data`: KahaDB (mensagens persistentes), `activemq.log` e `audit.log`. O ActiveMQ ajusta os limites de armazenamento ao espaço livre do volume e avisa no log quando o reduz.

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
| `extraEnv` | Variáveis de ambiente extras (lista de EnvVar; aceita `valueFrom`). | `[]` | `[{name: TZ, value: America/Sao_Paulo}]` |
| `extraEnvFrom` | Carrega todas as chaves de ConfigMaps/Secrets como variáveis. | `[]` | `[{configMapRef: {name: activemq-env}}]` |
| `extraVolumes` | Volumes extras do pod. | `[]` | `[{name: tmp, emptyDir: {medium: Memory}}]` |
| `extraVolumeMounts` | Pontos de montagem extras no container. Um volume montado num dos [diretórios graváveis](#filesystem-somente-leitura) substitui o `emptyDir` do chart. | `[]` | `[{name: tmp, mountPath: /tmp}]` |
| `extraInitContainers` | Init containers extras (depois do `copy-conf`), com os defaults de securityContext do container. Com `restartPolicy: Always`, viram sidecars nativos (Kubernetes ≥ 1.29). | `[]` | `[{name: init, image: docker.io/library/busybox:1.38, command: [true]}]` |
| `extraContainers` | Containers extras no pod (sidecars). Imagens com USER root precisam de `securityContext.runAsUser` no item em Kubernetes puro. | `[]` | `[{name: sidecar, image: docker.io/library/busybox:1.38, command: [sleep, infinity]}]` |

### Filesystem somente leitura

O container roda com o filesystem da imagem somente leitura (`readOnlyRootFilesystem: true`, padrão da biblioteca `common`). Além do volume de dados, a imagem grava nos caminhos abaixo, e o chart monta um `emptyDir` em cada um:

| Caminho | Conteúdo |
| :------ | :------- |
| `/opt/apache-activemq/conf` | configuração do broker. O entrypoint aplica as credenciais com `sed -i` nesses arquivos. O init container `copy-conf` (mesma imagem) copia a configuração da imagem para o volume a cada início |
| `/opt/apache-activemq/tmp` | diretórios de trabalho do Jetty (console web) |
| `/tmp` | temporários da JVM |

Para trocar um desses `emptyDir`, monte outro volume no mesmo caminho: o do chart é omitido.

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
helm install broker <nome-do-repositorio>/activemq-classic -f tmp-values.yaml
```

Se `/opt/apache-activemq/conf` for substituído (por exemplo, por um ConfigMap com um `activemq.xml` próprio), o chart também omite o `copy-conf`, e o volume precisa trazer a configuração completa. Nesse caso, o entrypoint não consegue aplicar as credenciais num ConfigMap (somente leitura); deixe `auth.*.username` vazios e configure a autenticação nos próprios arquivos.

Sidecars e init containers extras também recebem `readOnlyRootFilesystem: true` por padrão: monte um volume em cada caminho em que eles gravam.

## Atualização a partir da 0.1.x

A 1.0.0 passou a usar a biblioteca `common` e tem mudanças incompatíveis:

* **Credenciais:** `config.{connection,jmx,web}.{user,password}` viraram `auth.{connection,jmx,web}.{username,password}`. Na 0.1.x o Secret era criado, mas não chegava ao pod: as credenciais nunca valeram. Agora valem, e o console passa a ter senha (usuário `admin`, senha gerada). O Secret `<fullname>` muda de formato (chaves `web-password`, `connection-password` e `jmx-password`).
* **Réplicas:** `autoscaling` e o HPA (que apontava para um Deployment inexistente) foram removidos, e `replicaCount` aceita só 0 ou 1.
* **Persistência:** o StatefulSet ganhou o `volumeClaimTemplates` `data` (PVC de 8Gi). Esse campo é imutável, então o `helm upgrade` de um release da 0.1.x falha (`spec: Forbidden: updates to statefulset spec`). A 0.1.x não tinha volume, então não há dados a preservar: apague o StatefulSet antes do upgrade.

  ```bash
  kubectl delete statefulset <release>-activemq-classic
  helm upgrade <release> <nome-do-repositorio>/activemq-classic -f my-values.yaml
  ```

  Num release do geoserver, o StatefulSet é o `<release>-activemq`.
* **Porta OpenWire:** o nome da porta mudou de `jms` para `openwire` (o número continua 61616).
* **Pod:** roda como UID 1000 e grupo 0 fora do OpenShift, com o filesystem da imagem somente leitura. As probes passaram a ser TCP na porta OpenWire, e a ServiceAccount não monta mais o token.

## Contribuições

Abra uma issue ou um pull request em <https://github.com/nds-cprm/helm-charts>.
