# Chart Helm do GeoServer

![GeoServer](https://geoserver.org/img/geoserver-logo.png)

Implanta o [GeoServer](https://geoserver.org/) com a imagem não-root [`ndscprm/geoserver`](https://github.com/nds-cprm/geoserver-oci), sozinho ou em cluster:

* **Sozinho** (padrão): um Deployment (`<fullname>-master`), que atende em `/geoserver`.
* **Cluster** (`cluster.enabled`): o master (Deployment, uma réplica) fica com a administração em `/geoserver-admin`, e os slaves (StatefulSet, escaláveis) atendem o público em `/geoserver`. As mudanças feitas no master chegam aos slaves pelo [JMS Cluster](https://docs.geoserver.org/main/en/user/community/jms-cluster/index.html), com o ActiveMQ do subchart [`activemq-classic`](../activemq-classic) como broker.

Na frente, um Ingress do próprio chart ou o subchart [`nginx`](../nginx) (`nginx.enabled`), que junta a página inicial, o master e os slaves num host só e bloqueia a API REST dos slaves.

## Pré-requisitos

* Kubernetes ≥ 1.23, Helm 3.
* Testado no minikube (Pod Security `restricted`) e feito para OpenShift/OKD (SCC `restricted-v2`).
* Imagem `ndscprm/geoserver` não-root (`USER 1000:0`), publicada a partir de dezembro de 2026. As imagens anteriores rodam como root: fora do OpenShift, o `runAsNonRoot` do chart recusa o pod.

Os containers rodam sem root, sem escalada de privilégio, sem capabilities, com seccomp `RuntimeDefault` e com o filesystem somente leitura. No OpenShift/OKD, a SCC atribui o UID (arbitrário, grupo 0), e a imagem funciona assim.

## Instalação

```bash
helm repo add nds-cprm https://nds-cprm.github.io/helm-charts/
helm repo update
helm upgrade --install geo nds-cprm/geoserver -f my-values.yaml
```

Da cópia local do repositório:

```bash
helm dependency build charts/geoserver
helm upgrade --install geo charts/geoserver -f my-values.yaml
```

Teste (um pod por componente: master, slaves, ActiveMQ e nginx, se ligados) e desinstalação:

```bash
helm test geo
helm uninstall geo
```

O usuário inicial do GeoServer é `admin`, com a senha `geoserver`: troque-a na primeira entrada (no cluster, no master).

## Cluster

```yaml
cluster:
  enabled: true
persistence:
  data:
    storageClass: nfs-client
    accessModes: [ReadWriteOnce, ReadOnlyMany]
  cache:
    storageClass: nfs-client
slave:
  replicaCount: 2
```

* O master grava o diretório de dados no PVC `<fullname>-data`. Cada slave copia esse diretório para um `emptyDir` próprio (`slave.dataEmptyDir`) no início do pod, pelo init container `copy-geoserver-data`, e depois recebe as mudanças pelo JMS. O PVC de dados precisa ser montável pelos slaves, que podem estar em outros nós: `ReadOnlyMany` ou `ReadWriteMany` (NFS, por exemplo).
* O cache do GeoWebCache (`<fullname>-cache`, `ReadWriteMany`) é montado em todos os pods (`GEOWEBCACHE_CACHE_DIR`). Os slaves gravam nele os tiles que geram. Uma pasta `gwc/` no diretório de dados do master (cache de antes de ligar o cluster) não é copiada para os slaves e pode ser apagada.
* Com `cluster.enabled`, os dois PVCs são sempre criados, mesmo com `persistence.*.enabled: false`.
* O master tem uma réplica só: ele grava o diretório de dados. Escale os slaves (`slave.replicaCount` ou `slave.autoscaling`).
* O `cluster.properties` de cada componente vem de um ConfigMap montado em `/etc/geoserver/cluster`. A imagem o copia a cada início para um diretório temporário (`/srv/geoserver/cluster`), porque o GeoServer reescreve o arquivo. Por padrão, o chart gera os ConfigMaps `<fullname>-master-cluster` e `<fullname>-slave-cluster` a partir dos values (`cluster.*` e `slave.config.cluster.connection`); uma mudança neles faz rollout. Mudanças feitas na página do JMS Cluster na interface valem até o pod ser recriado.
* ConfigMap próprio: `cluster.existingConfigMap.master` e `cluster.existingConfigMap.slave` (aceitam `tpl`), com a chave `cluster.properties`. Os outros arquivos do ConfigMap (por exemplo `broker.xml`, com `embeddedBroker`) também são copiados. Os values `cluster.readOnly`, `durable`, `embeddedBroker` e `brokerURL` não valem para esse componente, e o chart não acompanha mudanças no ConfigMap: depois de alterá-lo, recrie os pods (`kubectl rollout restart`). Exemplo do slave:

  ```properties
  toggleMaster=false
  toggleSlave=true
  readOnly=enabled
  durable=false
  embeddedBroker=disabled
  brokerURL=tcp://geo-activemq:61616
  topicName=VirtualTopic.geoserver
  connection=enabled
  connection.retry=10
  connection.maxwait=500
  group=geoserver-cluster
  ```

  O `wait-for-broker` continua lendo o `cluster.brokerURL` (ou o subchart): mantenha os dois iguais, ou desligue-o com `cluster.waitForBroker.enabled: false`.
* **Nome do nó no broker:** a imagem usa o nome do pod como `instanceName` (`<fullname>-slave-0`, `-1`...), que é o nome da fila do slave no ActiveMQ (`Consumer.<instanceName>.VirtualTopic.geoserver`). Um slave recriado volta à mesma fila e aplica as mudanças feitas enquanto estava fora (testado no minikube, com workspaces criados e apagados durante o reinício e com a escala reduzida e aumentada). Não defina `instanceName` num ConfigMap próprio de slave: o arquivo vale para todas as réplicas, e com o nome repetido elas dividem a fila (cada mensagem chega a um slave só).
* Antes do GeoServer, o init container `wait-for-broker` espera a porta do broker (`cluster.waitForBroker`). Sem ele, um pod que sobe antes do ActiveMQ esgota as tentativas de registro e fica sem replicação até ser recriado. Com o broker no ar, uma reinicialização do ActiveMQ não interrompe a replicação.
* Broker externo: `cluster.brokerURL` (por exemplo `tcp://broker.exemplo:61616`; com `failover:(...)`, o init container não espera). Broker embutido no GeoServer: `cluster.embeddedBroker: true`. Os dois casos dispensam o subchart, mas ele continua instalado com `cluster.enabled` (a condição do subchart é essa).
* O ActiveMQ 1.x tem o console protegido por senha gerada (Secret `<release>-activemq`) e o OpenWire sem autenticação. Ver o [README do activemq-classic](../activemq-classic/README.md).

### Limitações do JMS Cluster

* **Escala reduzida:** a fila de um slave removido (por exemplo `<fullname>-slave-2` depois de diminuir as réplicas, também pelo HPA) fica no ActiveMQ acumulando as mensagens do master até a réplica voltar, quando são aplicadas. Se a escala não for voltar, apague a fila pelo console do ActiveMQ (aba *Queues*).
* **O que replica:** workspaces, namespaces, stores, camadas, estilos (com os arquivos SLD) e as configurações globais e dos serviços. **Não replica** arquivos de dados (GeoTIFF, shapefile enviados ao diretório de dados do master): o slave recebe a configuração do store, mas o arquivo só chega quando o pod é recriado (cópia do diretório de dados). Dados usados em cluster ficam fora do diretório de dados, num banco (PostGIS) ou num volume compartilhado montado no mesmo caminho em todos os pods (`extraVolumes`/`extraVolumeMounts`). O mesmo vale para os arquivos de mapeamento do App-Schema (`workspaces/<ws>/<store>/*.xml`) e o `app-schema-cache`: depois de criar ou mudar um mapeamento no master, faça o `rollout restart` dos slaves.
* **Workspace, namespace e datastore padrão (Java 17 e 21):** a troca do padrão no master não chega aos slaves. A extensão tenta serializar o catálogo inteiro e o Java recusa (`No converter available` no log do master, com `ReentrantLock` ou `AccessControlContext`). Abrir o módulo com `--add-opens` só muda o erro de pacote, e o GeoServer 2.28 exige Java 17 ou mais novo. Depois de trocar um padrão no master, recrie os slaves, que copiam o diretório de dados de novo:

  ```bash
  kubectl rollout restart statefulset <fullname>-slave
  ```

  Ao criar o primeiro workspace ou o primeiro store de um workspace, cada slave define o próprio padrão ao receber o item, e o resultado fica igual ao do master.
* **Nunca recarregue o catálogo do master** (`/rest/reload`, botão "Reload" da interface): o master envia a criação de todos os recursos aos slaves. Também não altere a configuração pelos slaves: a interface deles já vem desligada (`slave.config.console.disabled`), e a REST e a REST do GeoWebCache também (`slave.config.rest.disabled`, 403 inclusive para o administrador, por qualquer caminho: Ingress do chart, nginx ou Service). Com a REST ligada, uma mudança por um slave não seria replicada e sumiria no reinício, e um `truncate`/`masstruncate` limparia o cache compartilhado. O nginx do chart também responde 404 em `<slave>/rest` e `<slave>/gwc/rest`. A opção `readOnly` do `cluster.properties` não fecha a REST: ela só impede o nó de gravar as mudanças no disco.
* **GeoFence (por exemplo, com o GeoNode):** a imagem `ndscprm/geoserver` não traz a extensão, mas numa imagem que a tenha, as regras devem ficar num banco compartilhado por todos os nós (o GeoNode usa o próprio PostGIS, em `geofence/geofence-datasource-ovr.properties`), e o JMS não replica nem o cache de regras nem a invalidação dele. Quem chama `PUT /rest/geofence/ruleCache/invalidate` (ou o apelido `/rest/ruleCache/invalidate`) só no master (o GeoNode faz isso a cada mudança de permissão) deixa os slaves com as regras antigas até o cache deles expirar: no GeoServer 2.28, por padrão, `cacheRefresh=30000` e `cacheExpire=60000` (ms), ou seja, no máximo cerca de 1 minuto. Opções:
  1. aceitar a janela padrão (os slaves só servem leitura);
  2. encurtá-la no `geofence/geofence.properties` do diretório de dados do master, que os slaves copiam ao iniciar (mais consultas ao banco de regras):

     ```properties
     cacheRefresh=10000
     cacheExpire=15000
     ```

  3. invalidar o cache em todos os nós: a aplicação chama o `invalidate` também em cada slave, com os endereços dos pods obtidos pelo Service headless `<fullname>-slave-hl` (resolve para o IP de cada pod pronto). No GeoNode, isso é uma mudança na função `invalidate_cache` de `geonode/geoserver/geofence.py`.
* Segurança (usuários, grupos, papéis, filtros de autenticação) e a configuração do GeoWebCache não são citadas na documentação da extensão como replicadas: mudanças nelas também pedem o `rollout restart` dos slaves.

### GeoWebCache no cluster

Todos os nós usam o mesmo cache. Configure no master:

* **Provedor de lock:** em *Tile Caching > Caching Defaults*, use o provedor de lock por arquivo NIO (`nioLock`). O padrão, em memória, não coordena os nós: dois pods podem gerar o mesmo metatile ao mesmo tempo. Não há corrupção, porque o tile é gravado num arquivo temporário e renomeado; há só trabalho repetido. A configuração fica no `gwc-gs.xml` do diretório de dados, e os slaves a recebem ao subir.
* **Disk quota:** com o armazenamento H2 padrão, o banco da cota fica no cache compartilhado, e vários nós não podem abrir o mesmo arquivo H2. Para limitar o tamanho do cache no cluster, use o armazenamento JDBC (PostgreSQL), ou deixe a cota desligada (padrão).
* **Gridsets e blobstores:** ficam no `geowebcache.xml` do cache compartilhado, que os slaves só leem ao subir. Depois de mudá-los no master, faça o `rollout restart` dos slaves. As camadas em cache (`gwc-layers/`) e os padrões (`gwc-gs.xml`) ficam no diretório de dados e seguem a mesma regra.
* A limpeza do cache quando uma camada ou estilo muda é feita pelo master. Como o cache é o mesmo, vale para todos os nós (o cache em memória do GeoWebCache, *in-memory BlobStore caching*, deve ficar desligado, padrão, porque cada slave manteria os tiles antigos).

## Acesso

### Ingress do chart

```yaml
ingress:
  enabled: true
  className: nginx          # openshift-default no OpenShift/OKD
  host:
    name: geoserver.exemplo.gov.br
    tlsSecretName: geoserver-tls
```

Um host, com o caminho do master e, no cluster, o dos slaves. A URL também vira o `PROXY_BASE_URL` de cada componente (a menos que `config.proxyBaseURL` seja informado) e entra na whitelist de CSRF.

### nginx (subchart)

```yaml
nginx:
  enabled: true
  ingress:
    enabled: true
    className: nginx
    hosts:
      - host: geoserver.exemplo.gov.br
```

O chart cria o ConfigMap `<release>-geoserver-nginx` com o `default.conf` (página inicial em `/`, master, slaves e `<slave>/rest` respondendo 404) e o `index.html` (redireciona para o GeoServer). Os values padrão `nginx.extraVolumes` e `nginx.extraVolumeMounts` montam esse ConfigMap: se você redefinir essas listas, mantenha os itens `geoserver-nginx`. O nginx não reinicia quando o ConfigMap muda (o checksum de templates do chart pai não chega ao subchart): use `kubectl rollout restart deployment/<release>-nginx`.

Use o Ingress do nginx ou o do chart, não os dois no mesmo host.

## Configuração do GeoServer

O `config` da raiz vale para o master e para os slaves; `master.config` e `slave.config` o sobrescrevem chave a chave. Ao contrário do merge do Helm, `false` e `""` do componente também valem, e listas são trocadas inteiras. O resultado vira variáveis de ambiente lidas pelo entrypoint da imagem (ConfigMaps `<fullname>-master` e `<fullname>-slave`; uma mudança faz rollout):

```yaml
config:                      # master e slaves
  jvm:
    JAVA_OPTS: "-XX:MaxRAMPercentage=65"
  csrf:
    whitelist: [geoserver.exemplo.gov.br]
master:
  config:
    jvm:
      JAVA_OPTS: "-XX:MaxRAMPercentage=70"   # só no master; a whitelist da raiz continua
```

Os slaves trazem padrões próprios em `slave.config` (`console.disabled: true`, `rest.disabled: true`, `cors.allowedOrigins: ["*"]`), que vencem o `config` da raiz: para mudá-los nos slaves, use `slave.config`. `contextPath` e `proxyBaseURL` só valem por componente, e `rest` e `cluster` só em `slave.config`; o template os recusa no `config` da raiz.

| Value | Variável | Padrão |
| --- | --- | --- |
| `contextPath` (só por componente) | `GEOSERVER_CONTEXT_PATH` | sem cluster `/geoserver`; com cluster, master `/geoserver-admin` e slaves `/geoserver`. Formato `/segmento[/segmento...]`, cada segmento só com letras, dígitos e `. _ ~ -`, sem barra no fim; a raiz `/`, `/ROOT` (que o Tomcat serviria na raiz), `.` e `..` são recusados. Com cluster, os dois contextos precisam ser diferentes e um não pode ficar dentro do outro (`/geoserver` e `/geoserver/admin`), porque o cookie de sessão de um iria junto para o outro; `/geoserver` e `/geoserver-admin` podem |
| `jvm.JAVA_OPTS`, `jvm.CATALINA_OPTS`, `jvm.GEOSERVER_OPTS` | as mesmas | vazios: só os padrões da imagem. Os valores são acrescentados depois dos padrões, que continuam valendo (uma opção repetida prevalece) |
| `proxyBaseURL` (só por componente) | `PROXY_BASE_URL` | a URL do Ingress do chart, se ligado |
| `console.disabled` | `GEOSERVER_CONSOLE_DISABLED` | master `false`, slaves `true`. Desligada, a interface responde 404, mas a REST continua aceitando o administrador |
| `rest.disabled` (só `slave.config`) | `security/rest.properties` da cópia do diretório de dados | `true`: `/rest` e `/gwc/rest` respondem 403 nos slaves; o OWS não muda |
| `cors.allowedOrigins` | `GEOSERVER_CORS_ALLOWED_ORIGINS` | master vazio (sem CORS), slaves `"*"`; ver [CORS](#cors) |
| `csrf.disabled`, `csrf.whitelist` | `GEOSERVER_CSRF_DISABLED`, `GEOSERVER_CSRF_WHITELIST` | proteção ligada; o host do Ingress do chart entra na whitelist |
| `marlinRenderer.disabled` | `GEOSERVER_DISABLE_MARLIN` | `false` |
| `appSchema.existingSecret` | `GEOSERVER_APPSCHEMA_PROPERTIES_FILE` (Secret montado) | vazio; ver [App-Schema](#app-schema) |

Outras variáveis entram por `extraEnv`/`extraEnvFrom` (na raiz, para os dois componentes, ou em `master.*`/`slave.*`).

Defina `resources.limits.memory`: com limite, a imagem usa 75% dele para o heap (`-XX:MaxRAMPercentage=75`), e o resto fica para a memória da JVM fora do heap. Sem limite, o heap vai até 4 GiB. Para outra proporção, use `config.jvm.JAVA_OPTS: "-XX:MaxRAMPercentage=60"`; um `-Xmx` fixo também substitui o padrão, mas precisa caber no limite. Antes, definir `GEOSERVER_OPTS` apagava as propriedades padrão da imagem (`forceXY`...), e por isso os values antigos as repetiam; agora a repetição é desnecessária e inofensiva.

### App-Schema

Os `${...}` dos mapeamentos do App-Schema (por exemplo, a senha do banco de origem) vêm de um arquivo `app-schema.properties`; variáveis de ambiente não são lidas. Ponha o arquivo num Secret e informe o nome em `config.appSchema.existingSecret`:

```bash
kubectl create secret generic geoserver-app-schema --from-file=app-schema.properties
```

```yaml
config:
  appSchema:
    existingSecret: geoserver-app-schema
```

O Secret precisa ter a chave `app-schema.properties`. O chart o monta em `/etc/geoserver/app-schema` no master e nos slaves (`master.config.appSchema` ou `slave.config.appSchema` trocam o Secret de um componente; `existingSecret: ""` o tira dele) e aponta `GEOSERVER_APPSCHEMA_PROPERTIES_FILE` para ele. Uma mudança no Secret só vale depois do `rollout restart`. Não ponha senhas em `jvm.*_OPTS`: o Tomcat grava os argumentos da JVM no log. Os schemas remotos (XSD) são baixados para `app-schema-cache` no diretório de dados; num cluster sem acesso à internet, deixe esse cache pronto no master (os slaves o recebem na cópia). Ver o [README da imagem](https://github.com/nds-cprm/geoserver-oci#app-schema).

### CORS

`config.cors.allowedOrigins` (só o master, porque o padrão dos slaves vence), `master.config.cors.allowedOrigins` e `slave.config.cors.allowedOrigins` (com `tpl`) aceitam:

| Valor | Efeito |
| --- | --- |
| `["*"]` (padrão dos slaves) | qualquer site lê as respostas, sem credenciais. Para OWS público e anônimo |
| lista de origens `http(s)://host[:porta]` | só essas origens; um pedido com `Origin` fora da lista recebe 403 do Tomcat |
| `[]` (padrão do master) | sem filtro: o navegador bloqueia as leituras entre sites, e o servidor não recusa nada |

O filtro libera `GET`, `POST`, `HEAD` e `OPTIONS` e os cabeçalhos `Content-Type`, `Accept`, `Origin` e `X-Requested-With` (POST com XML ou JSON do WFS-T, do WPS e da OGC API), e nunca libera credenciais: cookies e usuário e senha não valem em leituras de outros sites, então camadas protegidas continuam fora do alcance de outros sites mesmo com `*`.

* **Master:** não use `*`; a interface e a API REST ficam nele. Com uma lista, o chart acrescenta o host do Ingress do chart (`https://` e `http://`). Outro endereço público da interface (o Ingress do nginx, um proxy externo) precisa estar na lista: atrás de TLS, o Tomcat vê a interface em `https://` como outra origem, e os formulários dela recebem 403.
* **Slaves:** com `*`, um site externo aberto por alguém da rede interna também lê, pelo navegador dessa pessoa, o que os slaves servem sem login. Se algum slave só for acessível pela rede interna e tiver dados anônimos que não devem sair dela, use a lista de origens.
* Sem cluster, o master também atende o OWS público: para liberar portais de outros domínios, liste-os (ou use `*` se o master não tiver a interface exposta).

O template confere cada origem (`*` sozinho ou `http(s)://host[:porta]`, sem caminho nem barra no fim, como o navegador manda) e recusa valores fora desse formato.

### Probes

Padrão nos dois componentes: `<contexto>/index.html` na porta `http` (arquivo estático: responde também com a interface desligada, não cria sessão HTTP e não consulta o catálogo; o Tomcat só abre a porta depois de carregar o GeoServer). A startup probe espera até 10 minutos (`failureThreshold: 60`, período de 10 s), para catálogos grandes. Os values `livenessProbe`, `readinessProbe` e `startupProbe` de cada componente são combinados com o padrão; `enabled: false` desliga.

## Persistência

| Value | PVC | Montado em | Padrão |
| --- | --- | --- | --- |
| `persistence.data` | `<fullname>-data` | `/srv/geoserver/data` | desligado (`emptyDir`: a configuração se perde quando o pod é recriado); `ReadWriteOnce` + `ReadOnlyMany`, 5Gi |
| `persistence.cache` | `<fullname>-cache` | `/srv/geoserver/cache` (`GEOWEBCACHE_CACHE_DIR`) | desligado (o GeoWebCache usa o diretório de dados); `ReadWriteMany`, 5Gi |

Cada bloco aceita `existingClaim`, `storageClass` (`""` usa a classe padrão; `"-"` grava `storageClassName: ""`), `accessModes`, `size`, `volumeName`, `annotations`, `labels` e `keep` (mantém o PVC no `helm uninstall`).

Com o PVC de dados, o master usa a estratégia `Recreate` (o pod novo só sobe depois que o antigo sai); `master.strategy` troca.

A imagem aplica `umask 0007`: os arquivos criados pelo GeoServer ficam graváveis pelo grupo 0, e outro UID do mesmo grupo continua usando o volume.

## Filesystem somente leitura

O root filesystem dos containers é somente leitura (padrão da biblioteca `common`). O chart monta um `emptyDir` em cada caminho em que a imagem grava:

| Caminho | Conteúdo |
| --- | --- |
| `/tmp` | arquivos temporários, home do usuário (`user.home` da JVM) e arquivos do nss_wrapper |
| `/usr/local/tomcat/conf/Catalina` | contexto do Tomcat e `web.xml` (com o filtro de CORS), gerados pelo entrypoint a cada início |
| `/usr/local/tomcat/logs`, `/usr/local/tomcat/temp`, `/usr/local/tomcat/work` | Tomcat (o `temp` guarda o banco EPSG do GeoTools) |
| `/srv/geoserver/cluster` | `cluster.properties` (só com `cluster.enabled`) |

O diretório de dados e o cache têm volumes próprios ([Persistência](#persistência)).

Um volume do usuário em `extraVolumeMounts` no mesmo caminho substitui o `emptyDir` do chart. Por exemplo, `/tmp` em memória:

```yaml
extraVolumes:
  - name: tmp-memoria
    emptyDir:
      medium: Memory
      sizeLimit: 256Mi
extraVolumeMounts:
  - name: tmp-memoria
    mountPath: /tmp
```

```bash
helm upgrade --install geo nds-cprm/geoserver -f my-values.yaml -f tmp-values.yaml
```

## Atualização da 1.x

A 2.0.0 mantém os nomes dos recursos (`<fullname>-master`, `<fullname>-slave`, `-slave-hl`, os PVCs `<fullname>-data` e `<fullname>-cache`) e os selectors, então `helm upgrade` atualiza um release da 1.x no lugar. Antes:

1. **Values.** O template recusa, com mensagem, os values que mudaram:

   | 1.x | 2.0.0 |
   | --- | --- |
   | `pvc.data`, `pvc.cache` | `persistence.data`, `persistence.cache` |
   | `master.config.appSchema.propertiesFile`, `slave.config.appSchema.propertiesFile` | `config.appSchema.existingSecret` (Secret com a chave `app-schema.properties`; o chart monta o arquivo) |
   | `pvc.*.storage.className` | `persistence.*.storageClass` (`""` continua usando a classe padrão) |
   | `pvc.*.volumeName` | `persistence.*.volumeName` com `storageClass: "-"` (a 1.x gravava `storageClassName: ""` junto com o `volumeName`) |
   | `pvc.*.storage.size`, `pvc.*.storage.accessModes` | `persistence.*.size`, `persistence.*.accessModes` |
   | `master.autoscaling`, `master.replicaCount` > 1 | o master tem uma réplica; escale os slaves |
   | `nginx.overrides` | o ConfigMap do nginx é do chart (ver [nginx](#nginx-subchart)) |

   Os demais (`ingress.host`, `cluster.*`, `master.config`, `slave.config`, `initContainers`, `extraHosts`, `extraVolumes`, `extraVolumeMounts`) continuam com o mesmo nome; os da raiz valem para os dois componentes.

   Sem `storageClass: "-"`, um PVC criado pela 1.x com `volumeName` falha no upgrade (`spec is immutable`), porque a 2.0.0 omitiria o `storageClassName`.

2. **ActiveMQ.** O subchart vai da 0.1.x para a 1.0.1, que guarda os dados num `volumeClaimTemplate`. O upgrade falha (`updates to statefulset spec ... are forbidden`) até o StatefulSet antigo ser apagado (os dados da 0.1.x ficavam num `emptyDir`):

   ```bash
   kubectl delete statefulset <release>-activemq
   helm upgrade <release> nds-cprm/geoserver -f my-values.yaml
   ```

   O Ingress do ActiveMQ deixou de vir ligado por padrão (`activemq.ingress`), e o console passou a ter senha.

3. **Permissões.** A imagem não-root precisa gravar no diretório de dados e no cache. No OpenShift, os pods da 1.x já rodavam com o UID do namespace e o grupo 0, e os arquivos continuam acessíveis. Volumes gravados pela imagem antiga como root (fora do OpenShift) precisam, uma vez, de `chgrp -R 0` e `chmod -R g=u` (por um pod temporário com o PVC montado e permissão de root, num namespace que a permita).

Outras mudanças:

* CORS: as origens precisam ter esquema (`https://geoportal.exemplo.gov.br`, não `geoportal.exemplo.gov.br`; na 1.x, a forma sem esquema nunca casava com a origem que o navegador manda). A lista vazia deixa de recusar todo pedido de outro site (agora não há filtro), e os slaves passam a `*` por padrão. Ver [CORS](#cors).
* O `cluster.properties` passa a vir de um ConfigMap (gerado pelos values ou existente) a cada início; o que estava em `<dados>/cluster` no PVC deixa de ser usado. A imagem nova não lê mais as variáveis `CLUSTER_CONFIG_*` (só `CLUSTER_CONFIG_DIR`): se elas aparecerem em `extraEnv`, o log avisa que foram ignoradas.
* `config.proxyBaseURL` passa a valer também sem o Ingress do chart (a 1.x só o aplicava com `ingress.enabled`), e o host do Ingress entra de fato na whitelist de CSRF.
* As portas dos Services passaram a se chamar `http` (antes `tcp-8080`) e encaminham para a porta nomeada do container.
* Probes de startup, liveness e readiness (a 1.x tinha só liveness).
* O HPA dos slaves aponta para o StatefulSet (na 1.x apontava para um Deployment inexistente).
* O `helm test` testa o master e os slaves (na 1.x chamava um Service que não existia).

## Validação dos values

O chart traz um `values.schema.json`, aplicado no `install`, no `upgrade`, no `template` e no `lint`. Ele recusa, antes de criar qualquer recurso:

* tipos e valores inválidos (por exemplo `image.tag` numérico, `extraEnv` como mapa, `master.replicaCount` maior que 1, `brokerURL` sem protocolo do ActiveMQ, porta fora de 1–65535);
* `ingress.enabled` sem `ingress.host.name`;
* securityContext que a SCC `restricted-v2` do OpenShift/OKD (e o Pod Security `restricted`) barraria: `privileged`, `allowPrivilegeEscalation: true`, `runAsNonRoot: false`, `runAsUser: 0`, capabilities além de `NET_BIND_SERVICE`, seccomp fora de `RuntimeDefault`/`Localhost`.

O template recusa também os values da 1.x que mudaram ([Atualização da 1.x](#atualização-da-1x)), `contextPath` fora do formato, contextos iguais ou um dentro do outro no master e nos slaves e origens de CORS inválidas ([CORS](#cors)), `appSchema.propertiesFile` preenchido (saiu; use `config.appSchema.existingSecret`) e `contextPath`, `proxyBaseURL`, `rest` ou `cluster` no `config` da raiz. Chaves que o schema não conhece são aceitas.

## Parâmetros

A coluna "Exemplo" usa a forma compacta do YAML. O `values.yaml` traz outros exemplos comentados.

### Globais, imagem e nomes

| Parâmetro | Descrição | Padrão | Exemplo |
| --- | --- | --- | --- |
| `global.imageRegistry` | Registry de todas as imagens montadas pela `common` (inclusive dos subcharts e do `helm test`). | `""` | `mirror.gcr.io` |
| `global.imagePullSecrets` | Segredos de pull somados aos do chart. | `[]` | `[regcred]` |
| `image.repository` | Imagem do GeoServer. | `docker.io/ndscprm/geoserver` | |
| `image.tag` | Tag (vazia: `<appVersion>-java17`). Sempre entre aspas. | `""` | `"2.28.6-java17-20261204-033710"` |
| `image.pullPolicy` | Política de pull. | `IfNotPresent` | `Always` |
| `imagePullSecrets` | Segredos de pull. | `[]` | `[{name: regcred}]` |
| `nameOverride`, `fullnameOverride` | Nomes dos recursos. | `""` | |
| `containerPort` | Porta do Tomcat. | `8080` | |

### Segurança e ServiceAccount

| Parâmetro | Descrição | Padrão | Exemplo |
| --- | --- | --- | --- |
| `serviceAccount.create`, `.name`, `.annotations` | ServiceAccount do chart. | `true`, `""`, `{}` | |
| `automountServiceAccountToken` | Token da ServiceAccount nos pods. | `false` | |
| `master.podSecurityContext`, `slave.podSecurityContext` | Combinados com os defaults não-root. | `{}` | `{fsGroup: 0}` |
| `master.securityContext`, `slave.securityContext` | Combinados com os defaults do container. | `{}` | |

### Ingress

| Parâmetro | Descrição | Padrão | Exemplo |
| --- | --- | --- | --- |
| `ingress.enabled` | Cria o Ingress do chart. | `false` | `true` |
| `ingress.className` | IngressClass. | `""` | `openshift-default` |
| `ingress.annotations` | Anotações (com `tpl`). | `{}` | `{nginx.ingress.kubernetes.io/proxy-body-size: 100m}` |
| `ingress.host.name` | Host (com `tpl`). | `geoserver.minikube.local` | |
| `ingress.host.tlsSecretName` | Secret TLS; vazio: sem TLS. | `""` | `geoserver-tls` |

### Persistência e cluster

| Parâmetro | Descrição | Padrão | Exemplo |
| --- | --- | --- | --- |
| `persistence.data.*` | Diretório de dados ([Persistência](#persistência)). | desligado, 5Gi | `{enabled: true, storageClass: nfs-client}` |
| `persistence.cache.*` | Cache do GeoWebCache. | desligado, 5Gi | |
| `cluster.enabled` | JMS Cluster (master + slaves + ActiveMQ). | `false` | `true` |
| `cluster.readOnly` | Slaves somente leitura. | `false` | |
| `cluster.durable` | Assinatura durável do tópico. | `false` | |
| `cluster.embeddedBroker` | Broker embutido no GeoServer. | `false` | |
| `cluster.brokerURL` | Broker externo; vazio usa o subchart. | `""` | `tcp://broker:61616` |
| `cluster.waitForBroker.enabled`, `.timeout` | Init container que espera o broker. | `true`, `300` | |
| `cluster.existingConfigMap.master`, `.slave` | ConfigMaps existentes com o `cluster.properties` (com `tpl`); vazio: gerados pelo chart. | `""` | `geo-cluster-slave` |

### Master e slaves

Na raiz, `config.*` é a configuração do GeoServer comum aos dois componentes ([tabela](#configuração-do-geoserver)); exemplo: `config: {appSchema: {existingSecret: geoserver-app-schema}}`.

Os dois componentes aceitam os mesmos parâmetros, em `master.*` e `slave.*`:

| Parâmetro | Descrição | Padrão | Exemplo |
| --- | --- | --- | --- |
| `replicaCount` | Réplicas (master: 0 ou 1). | `1` | |
| `strategy` | Só no master. Vazio: `Recreate` com o PVC de dados. | `{}` | `{type: RollingUpdate}` |
| `terminationGracePeriodSeconds` | Tempo para o Tomcat sair. | `30` | |
| `podAnnotations`, `podLabels` | Do template do pod (com `tpl`). | `{}` | |
| `service.type`, `.port`, `.annotations` | Service do componente (e as opções da `common`). | `ClusterIP`, `8080` | `{port: 80}` |
| `resources` | Recursos do container. | `{}` | `{limits: {memory: 5Gi}}` |
| `livenessProbe`, `readinessProbe`, `startupProbe` | Combinados com as probes padrão. | `{}` | `{periodSeconds: 15}` |
| `config.*` | Sobrescreve o `config` da raiz chave a chave ([tabela](#configuração-do-geoserver)). | slaves: `console`, `rest` e `cors` próprios | |
| `extraEnv`, `extraEnvFrom`, `initContainers`, `extraContainers`, `extraHosts`, `extraVolumes`, `extraVolumeMounts` | Extras do componente, somados aos da raiz. | `[]` | |
| `nodeSelector`, `tolerations`, `affinity`, `topologySpreadConstraints`, `priorityClassName` | Agendamento. | vazios | |
| `slave.dataEmptyDir` | `emptyDir` do diretório de dados de cada slave. | `{sizeLimit: 1Gi}` | `{sizeLimit: 5Gi}` |
| `slave.config.cluster.connection.*` | `enabled`, `retry`, `maxWait` da conexão do slave ao broker. | `true`, `10`, `500` | |
| `slave.autoscaling.*` | HPA dos slaves (`autoscaling/v2`). | desligado, 1–3, CPU 80% | `{enabled: true, maxReplicas: 6}` |
| `slave.pdb.*` | PodDisruptionBudget dos slaves. | desligado | `{enabled: true, minAvailable: 1}` |

### Extras dos pods (raiz)

| Parâmetro | Descrição | Padrão | Exemplo |
| --- | --- | --- | --- |
| `extraEnv` | Variáveis (lista do Kubernetes). | `[]` | `[{name: TZ, value: America/Sao_Paulo}]` |
| `extraEnvFrom` | `envFrom`. | `[]` | `[{secretRef: {name: geoserver-extra}}]` |
| `initContainers`, `extraContainers` | Init containers e sidecars (defaults não-root). | `[]` | |
| `extraHosts` | Entradas do `/etc/hosts`. | `[]` | `[{ip: 10.0.0.10, hostnames: [banco.local]}]` |
| `extraVolumes`, `extraVolumeMounts` | Volumes extras (fontes, por exemplo). | `[]` | |

### Subcharts

| Parâmetro | Descrição | Padrão |
| --- | --- | --- |
| `activemq.*` | Values do [activemq-classic](../activemq-classic/README.md) (instalado com `cluster.enabled`). | `{}` |
| `nginx.enabled` | Instala o [nginx](../nginx/README.md). | `false` |
| `nginx.extraVolumes`, `nginx.extraVolumeMounts` | Montam o ConfigMap `<release>-geoserver-nginx`. | ver o `values.yaml` |
| `nginx.*` | Demais values do nginx (Ingress, recursos...). | |

## Contribuições

Pull requests em <https://github.com/nds-cprm/helm-charts>.
