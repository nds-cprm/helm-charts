# Chart Helm do MapServer

Este chart implanta o [MapServer](https://mapserver.org/) com a imagem [`ndscprm/mapserver`](https://github.com/nds-cprm/mapserver-oci). A imagem é o MapServer 8 compilado com suporte a Oracle Spatial, PostGIS, OGR/GDAL e OGC API. Ela publica WMS, WFS, WCS e OGC API Features.

A imagem fala **só FastCGI**, não HTTP. O Service é sempre `ClusterIP` e não é exposto para fora do cluster. Um [proxy reverso](#proxy-reverso) com suporte a FastCGI (o chart `nginx` deste repositório, por exemplo) fica na frente, e é ele que recebe o Ingress ou a Route.

## Pré-requisitos

* Kubernetes 1.23 ou mais recente. Testado no minikube (namespace com Pod Security `restricted`) e preparado para o OpenShift/OKD (SCC `restricted-v2`).
* Um proxy reverso com suporte a FastCGI na frente (ver [Proxy reverso](#proxy-reverso)).

O container roda como não-root (`runAsNonRoot`, sem escalação de privilégio, sem capabilities, seccomp `RuntimeDefault`), com o filesystem da imagem somente leitura.

* **UID.** A imagem roda como `1000:0`, e o chart não fixa UID. Ela funciona com qualquer UID do grupo 0: no OpenShift/OKD, a SCC atribui o UID.
* **Mapfiles somente leitura.** O MapServer carrega qualquer `.map` dentro de `/var/lib/mapserver`, então o processo dele não pode gravar ali. O chart monta o volume de dados com `readOnly: true`; monte os seus volumes da mesma forma.

## Instalação

```bash
helm repo add <nome-do-repositorio> https://nds-cprm.github.io/helm-charts/
helm repo update
helm install mapas <nome-do-repositorio>/mapserver
```

A partir de uma cópia deste repositório:

```bash
helm dependency build charts/mapserver
helm install mapas charts/mapserver
```

Para mudar a configuração, passe um arquivo de values com `-f` (vale também no `helm upgrade`):

```bash
helm upgrade --install mapas <nome-do-repositorio>/mapserver -f my-values.yaml
```

Para testar a instalação:

```bash
helm test mapas
```

O teste faz um pedido FastCGI pelo Service, com o `cgi-fcgi` da própria imagem, para o alias `HEALTHCHECK` do `mapserver.conf` (um PNG vazio de 1×1). Com `fcgiWebServerAddrs`, o pod do teste é recusado e o teste falha.

Para desinstalar:

```bash
helm uninstall mapas
```

Com `persistence.keep: true` (padrão), o PVC `<fullname>` fica. Apague-o à parte, se for o caso.

## Proxy reverso

O proxy recebe HTTP e repassa os pedidos de `/mapserver` ao Service `<fullname>:8080` por FastCGI. Exemplo com o chart `nginx` deste repositório, no mesmo namespace, com um release `mapas` do mapserver:

```nginx
# default.conf
server {
    listen 8080;
    server_tokens off;
    absolute_redirect off;

    location / { return 404; }
    location = /healthz { return 200 "ok\n"; }

    # /mapserver?map=... (WMS, WFS, WCS) e /mapserver/<ALIAS>/ogcapi/... (OGC API).
    # Regex, e não o prefixo /mapserver, que mandaria também /mapserverfoo.
    location ~ ^/mapserver(/|$) {
        fastcgi_split_path_info ^(/mapserver)(/.*)$;
        include fastcgi_params;
        fastcgi_param PATH_INFO $fastcgi_path_info;
        fastcgi_pass mapas-mapserver:8080;
        # o MapServer não tem tempo limite próprio: um GetMap lento prende um worker
        fastcgi_read_timeout 60s;
        fastcgi_buffer_size 16k;
        fastcgi_buffers 16 64k;
    }
}
```

```yaml
# proxy-values.yaml (chart nginx)
extraVolumes:
  - name: conf
    configMap:
      name: mapas-proxy-conf
extraVolumeMounts:
  - name: conf
    mountPath: /etc/nginx/conf.d
    readOnly: true
livenessProbe:
  httpGet:
    path: /healthz
readinessProbe:
  httpGet:
    path: /healthz
ingress:
  enabled: true
  hosts:
    - host: mapas.example.org
```

```bash
kubectl create configmap mapas-proxy-conf --from-file=default.conf
helm install mapas-proxy <nome-do-repositorio>/nginx -f proxy-values.yaml
curl 'https://mapas.example.org/mapserver?map=DEFAULT&SERVICE=WMS&REQUEST=GetCapabilities'
```

O `fastcgi_split_path_info` põe o caminho da OGC API (`/mapserver/DEFAULT/ogcapi/...`) no `PATH_INFO`. Os links da OGC API e o `OnlineResource` do WMS vêm do mapfile (`oga_onlineresource` e `ows_onlineresource`): publique em `/mapserver` ou mude os dois juntos.

### Acesso à porta FastCGI

Quem fala FastCGI direto com a porta 8080 pode mudar opções do GDAL a cada pedido (o ambiente que o MapServer lê em cada requisição são os parâmetros FastCGI dela). As opções do MapServer que decidem qual arquivo é aberto ficam fixadas no [`mapserver.conf`](#mapserverconf); as do GDAL não podem ser fixadas uma a uma. Por isso, só o proxy deve chegar na porta:

* **`networkPolicy`** (recomendado): só os pods de `networkPolicy.from` (e o do `helm test`) entram na porta FastCGI. Depende de um CNI que aplique NetworkPolicy; o OpenShift aplica, e o minikube só com um CNI como o Calico.

  ```yaml
  networkPolicy:
    enabled: true
    from:
      - podSelector:
          matchLabels:
            app.kubernetes.io/instance: mapas-proxy
  ```

* **`fcgiWebServerAddrs`**: lista de IPs exatos aceitos pela `libfcgi` (`FCGI_WEB_SERVER_ADDRS`). Serve só para um proxy de IP fixo, porque não aceita faixas.

## Mapfiles

Os mapfiles e os dados ficam em `/var/lib/mapserver` e são pedidos por caminho (`map=/var/lib/mapserver/...`) ou por um alias do `mapserver.conf` (`map=<ALIAS>`). Os caminhos relativos de um mapfile (`SHAPEPATH`, `INCLUDE`, `FONTSET`, `SYMBOLSET`) partem do diretório dele. A imagem traz um mapfile de exemplo em `/var/lib/mapserver/data/default.map` (alias `DEFAULT`, camada `countries`).

* **ConfigMap e Secret** (mapfiles e arquivos pequenos, até 1 MiB): por `extraVolumes`/`extraVolumeMounts`, num subdiretório de `/var/lib/mapserver`. Um Secret serve para mapfiles com credenciais no `CONNECTION`; para não guardar a senha em claro, veja [msencrypt](#senhas-criptografadas-msencrypt). Para juntar vários, use um volume `projected`:

  ```yaml
  extraVolumes:
    - name: mapfiles
      projected:
        sources:
          - configMap:
              name: mapas-mapfiles      # kubectl create configmap mapas-mapfiles --from-file=maps/
          - secret:
              name: mapas-oracle
  extraVolumeMounts:
    - name: mapfiles
      mountPath: /var/lib/mapserver/maps
      readOnly: true
  config:
    maps:
      GEOLOGIA: /var/lib/mapserver/maps/geologia.map
  ```

* **PVC** (dados grandes: shapefiles, rasters): `persistence.enabled`, montado somente leitura em `persistence.mountPath` (padrão `/var/lib/mapserver/data`, que esconde o exemplo e o alias `DEFAULT`). O chart não grava no volume: preencha-o por outro pod (o padrão é `ReadWriteMany`) ou use `persistence.existingClaim`.

Mudanças em ConfigMaps e Secrets externos não reiniciam os pods. Um mapfile alterado vale no próximo pedido, mas o `mapserver.conf` só é lido quando cada worker inicia: use `kubectl rollout restart deployment/<fullname>`.

## mapserver.conf

O MapServer 8 exige um arquivo de configuração. Sem `config.file`, o chart gera um a partir do da imagem (ConfigMap `<fullname>-config`, montado em `/etc/mapserver/mapserver.conf`), e uma mudança nele faz rollout dos pods. O arquivo gerado traz:

* as opções fixadas contra parâmetros FastCGI, que não podem ser trocadas: `MS_MAP_BAD_PATTERN` (recusa `//`, `/../` e `,` no `map=`), `MS_MAPFILE_PATTERN "\.map$"`, `MS_MAPFILE ""` (um pedido sem `map=` falha) e `MS_CONTEXT_PATTERN "^$"` (arquivos de contexto WMS desligados);
* `MS_MAP_PATTERN`, de `config.mapPattern` (padrão `^/var/lib/mapserver/`);
* os aliases de `config.maps` e as opções extras de `config.env` (MapServer, GDAL ou PROJ, com prioridade sobre o ambiente);
* `MS_ENCRYPTION_KEY`, com `msencrypt.enabled`;
* o alias `HEALTHCHECK`, usado pelas probes e pelo `helm test`.

```yaml
config:
  maps:
    DEFAULT: null                                   # remove o alias do exemplo
    GEOLOGIA: /var/lib/mapserver/maps/geologia.map  # map=GEOLOGIA
  env:
    PROJ_NETWORK: "OFF"
```

Os valores entram no arquivo como estão, entre aspas (não podem ter aspas). Nas expressões regulares, o leitor do `mapserver.conf` converte `\\` em `\`; veja o README da imagem.

Opções lidas só na inicialização, como `MS_DEBUGLEVEL` e `MS_ERRORFILE`, vão em `extraEnv`. Sem `MS_ERRORFILE`, os erros do MapServer vão para o log do container.

Para usar um `mapserver.conf` próprio (por exemplo, no mesmo ConfigMap dos mapfiles), informe o caminho em `config.file`. O chart deixa de gerar o ConfigMap e ignora `config.mapPattern`, `config.maps` e `config.env`. Parta do arquivo da imagem e mantenha as opções fixadas e o alias `HEALTHCHECK "/opt/geosgb/etc/healthcheck.map"`. Em `MAPS`, um caminho relativo parte do diretório do `mapserver.conf`. Com msencrypt, acrescente `MS_ENCRYPTION_KEY "/etc/mapserver-key/mskey"` (ou o nome de `msencrypt.existingSecretKey`).

### Senhas criptografadas (msencrypt)

O `msencrypt` da imagem criptografa senhas para o `CONNECTION` dos mapfiles, que o MapServer decifra com a chave informada em `MS_ENCRYPTION_KEY`:

```bash
kubectl exec deploy/mapas-mapserver -- sh -c 'msencrypt -keygen /tmp/mskey.txt && cat /tmp/mskey.txt; echo; msencrypt -key /tmp/mskey.txt "minha-senha"'
# 630FAA4B129AE47A9839B668BC63429E    <- msencrypt.key
# B4E00CE9BAD32B1507681611A7D6B595    <- no mapfile: password={B4E00CE9BAD32B1507681611A7D6B595}
```

```yaml
msencrypt:
  enabled: true
  key: 630FAA4B129AE47A9839B668BC63429E
  # ou: existingSecret: mapas-mskey (chave "mskey", ou existingSecretKey)
```

```
CONNECTION "host=db port=5432 dbname=geo user=geo password={B4E00CE9BAD32B1507681611A7D6B595}"
```

O chart grava a chave no Secret `<fullname>-msencrypt` (ou usa o `existingSecret`), monta-a em `/etc/mapserver-key` e a informa no `mapserver.conf`. A chave vai no `mapserver.conf`, e não numa variável de ambiente do container, porque no FastCGI o ambiente que o MapServer lê em cada pedido são os parâmetros FastCGI dele (ver o README da imagem).

## Configuração

### Validação dos values

O chart traz um `values.schema.json`, que o Helm aplica no `install`, no `upgrade`, no `template` e no `lint`. Ele recusa, antes de criar qualquer recurso:

* a falta de `image.repository`, `containerPort` ou `service.port`, e tipos ou valores inválidos (por exemplo `workers: 0`, `extraEnv` como mapa, `persistence.mountPath` relativo, `fcgiWebServerAddrs` com faixa);
* `service.type` diferente de `ClusterIP`;
* `msencrypt.key` que não seja uma chave do `msencrypt -keygen` (32 caracteres hexadecimais);
* aliases e opções inválidos em `config.maps` e `config.env` (nome fora de `[A-Za-z0-9_]`, aspas, o alias `HEALTHCHECK` e as opções fixadas);
* securityContext que a SCC `restricted-v2` do OpenShift/OKD (e o Pod Security `restricted`) barraria, no pod, no container e nos `extraInitContainers`/`extraContainers`: `privileged: true`, `allowPrivilegeEscalation: true`, `runAsNonRoot: false`, `runAsUser: 0`, capabilities adicionadas além de `NET_BIND_SERVICE` e seccomp diferente de `RuntimeDefault` ou `Localhost`.

Chaves que o schema não conhece são aceitas (uso como subchart).

Os parâmetros estão agrupados por assunto. A coluna "Exemplo" usa a forma compacta do YAML (`{chave: valor}` para mapas e `[...]` para listas). O `values.yaml` traz outros exemplos comentados.

### Globais

Valem para todas as imagens e todos os pods do chart, inclusive o do `helm test`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `global.openshift.adaptSecurityContext` | `auto`, `force` ou `disabled`. Em OpenShift/OKD, remove `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions`, que a SCC atribui. | `auto` | `force` |
| `global.imageRegistry` | Substitui o registry de todas as imagens do chart. Não altera `extraContainers`/`extraInitContainers`. | `""` | `harbor.example.org/dockerhub` |
| `global.imagePullSecrets` | Segredos de pull somados a `imagePullSecrets` (sem repetir), em todos os pods do chart. Nomes ou objetos `{name}`. | `[]` | `[mirror-cred]` |

### Imagem e nomes

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `image.repository` | Repositório da imagem. | `docker.io/ndscprm/mapserver` | `registry.example.org/mapserver` |
| `image.pullPolicy` | Política de pull (`IfNotPresent`, `Always`, `Never`). | `IfNotPresent` | `Always` |
| `image.tag` | Tag da imagem (em branco usa o `appVersion` do chart). Sempre entre aspas. As tags são móveis; as datadas fixam um build. `-py3.12-mapscript` traz o Python MapScript. | `""` (`8.6.7`) | `"8.6.7-py3.12-mapscript"` |
| `imagePullSecrets` | Segredos para pull de um registro privado. | `[]` | `[{name: registry-cred}]` |
| `nameOverride` | Substitui o nome do chart nos recursos. | `""` | `mapas` |
| `fullnameOverride` | Substitui o nome completo dos recursos. | `""` | `mapserver` |

### MapServer

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `workers` | Processos `mapserv` por pod (`MAPSERVER_WORKERS`). Um GetMap lento prende um worker até terminar. | `4` | `8` |
| `containerPort` | Porta FastCGI do container (`MAPSERVER_FCGI_PORT`, porta nomeada `fastcgi`). | `8080` | `9000` |
| `fcgiWebServerAddrs` | IPs exatos que podem abrir a porta FastCGI (`FCGI_WEB_SERVER_ADDRS`). Recusa também o `helm test`. | `[]` | `[10.0.0.5]` |
| `config.file` | `mapserver.conf` próprio. Vazio: o chart gera um ([mapserver.conf](#mapserverconf)). | `""` | `/var/lib/mapserver/maps/mapserver.conf` |
| `config.mapPattern` | `MS_MAP_PATTERN`: mapfiles aceitos por caminho. | `^/var/lib/mapserver/` | `"^/var/lib/mapserver/maps/"` |
| `config.maps` | Aliases (`map=<ALIAS>`), com caminho absoluto. Aceita `tpl`; `null` remove um alias. | `{DEFAULT: /var/lib/mapserver/data/default.map}` | `{GEOLOGIA: /var/lib/mapserver/maps/geologia.map}` |
| `config.env` | Opções extras no `ENV` do `mapserver.conf` (MapServer, GDAL, PROJ). Aceita `tpl`. | `{}` | `{PROJ_NETWORK: "OFF"}` |
| `msencrypt.enabled` | Liga a chave do msencrypt ([senhas criptografadas](#senhas-criptografadas-msencrypt)). | `false` | `true` |
| `msencrypt.key` | Chave do `msencrypt -keygen`, gravada no Secret `<fullname>-msencrypt`. | `""` | `630FAA4B129AE47A9839B668BC63429E` |
| `msencrypt.existingSecret` | Secret já existente com a chave (aceita `tpl`); o chart não cria nenhum. | `""` | `mapas-mskey` |
| `msencrypt.existingSecretKey` | Chave dentro do Secret existente. | `""` (`mskey`) | `mskey.txt` |

### Pod e container

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `replicaCount` | Número de réplicas (ignorado com `autoscaling.enabled`). | `1` | `3` |
| `resources` | Requisições e limites de recursos do container. | `{}` | `{requests: {cpu: 100m, memory: 256Mi}, limits: {memory: 1Gi}}` |
| `podAnnotations` | Anotações do pod (aceitam `tpl`). | `{}` | `{example.org/owner: geo}` |
| `podLabels` | Labels extras do pod (aceitam `tpl`); as de seleção, `version` e `managed-by` não são substituídas. | `{}` | `{example.org/team: geo}` |
| `livenessProbe` | Combinada com o padrão (`exec healthcheck`, a cada 30 s), chave a chave. Outro handler substitui o padrão; `enabled: false` desliga. | `{}` | `{failureThreshold: 6}` |
| `readinessProbe` | Idem (padrão: `exec healthcheck`, a cada 10 s). | `{}` | `{periodSeconds: 15}` |
| `startupProbe` | Idem (padrão: `exec healthcheck`, a cada 5 s, até 1 min). | `{}` | `{failureThreshold: 24}` |

O `healthcheck` da imagem faz um pedido FastCGI à porta local, para o alias `HEALTHCHECK`. Só passa quando um worker responde, e não depende dos mapfiles nem grava no log. Uma probe `tcpSocket` só veria a porta aberta pelo `spawn-fcgi`.

### Segurança e ServiceAccount

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `podSecurityContext` | securityContext do pod. Combinado com os defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`. Os campos `runAsUser`, `runAsGroup` e `fsGroup` são removidos no OpenShift/OKD. | `{}` | `{runAsUser: 1000680000, runAsGroup: 0}` |
| `securityContext` | securityContext do container (vale também para o pod do `helm test`). Combinado com os defaults `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]` e `readOnlyRootFilesystem: true` (ver [Filesystem somente leitura](#filesystem-somente-leitura)). | `{}` | `{runAsGroup: 0}` |
| `serviceAccount.create` | Cria uma ServiceAccount própria. | `false` | `true` |
| `serviceAccount.name` | Nome da ServiceAccount (gerado a partir do fullname se vazio e `create: true`). | `""` | `mapserver` |
| `serviceAccount.annotations` | Anotações da ServiceAccount. | `{}` | `{example.org/owner: geo}` |
| `automountServiceAccountToken` | Monta o token da ServiceAccount no pod. O MapServer não chama a API do Kubernetes. | `false` | `true` |

### Service e NetworkPolicy

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `service.type` | Só `ClusterIP`: a porta FastCGI não sai do cluster. | `ClusterIP` | `ClusterIP` |
| `service.port` | Porta FastCGI do Service (para a porta `fastcgi` do container). | `8080` | `9000` |
| `service.annotations` | Anotações do Service (aceitam `tpl`). | `{}` | `{example.org/backend: fastcgi}` |
| `service.sessionAffinity`, `service.internalTrafficPolicy`, `service.clusterIP`, `service.ipFamilyPolicy`, `service.ipFamilies` | Opções do Service. | não definidas | `{sessionAffinity: ClientIP}` |
| `networkPolicy.enabled` | Cria uma NetworkPolicy que só libera a porta FastCGI para `networkPolicy.from` e para o pod do `helm test`. | `false` | `true` |
| `networkPolicy.from` | Lista de `NetworkPolicyPeer` (aceita `tpl`). | `[]` | `[{podSelector: {matchLabels: {app.kubernetes.io/instance: mapas-proxy}}}]` |

### Persistência

Volume de dados montado somente leitura. Ver [Mapfiles](#mapfiles).

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `persistence.enabled` | Monta o PVC `<fullname>` (ou `existingClaim`). | `false` | `true` |
| `persistence.mountPath` | Onde montar o volume. | `/var/lib/mapserver/data` | `/var/lib/mapserver/dados` |
| `persistence.existingClaim` | PVC já existente (aceita `tpl`); o chart não cria nenhum. | `""` | `mapas-dados` |
| `persistence.storageClass` | StorageClass. `""` usa a padrão do cluster; `"-"` gera `storageClassName: ""` (só PVs pré-criados). | `""` | `nfs-client` |
| `persistence.accessModes` | Modos de acesso. | `[ReadWriteMany]` | `[ReadOnlyMany]` |
| `persistence.size` | Tamanho do PVC. | `100Mi` | `50Gi` |
| `persistence.volumeName` | PV específico. | `""` | `mapas-pv` |
| `persistence.annotations`, `persistence.labels` | Anotações e labels do PVC. | `{}` | `{example.org/backup: "true"}` |
| `persistence.keep` | Mantém o PVC no `helm uninstall` (e ao trocar para `existingClaim`). | `true` | `false` |

### Escala e disponibilidade

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `autoscaling.enabled` | Cria um HorizontalPodAutoscaler (`autoscaling/v2`). | `false` | `true` |
| `autoscaling.minReplicas`, `autoscaling.maxReplicas` | Limites de réplicas. | `1`, `5` | `2`, `10` |
| `autoscaling.targetCPUUtilizationPercentage` | Uso de CPU alvo (exige `resources.requests.cpu`). | `80` | `70` |
| `autoscaling.targetMemoryUtilizationPercentage` | Uso de memória alvo. | não definido | `80` |
| `pdb.enabled` | Cria um PodDisruptionBudget. Sem limites, usa `maxUnavailable: 1`. | `false` | `true` |
| `pdb.minAvailable`, `pdb.maxUnavailable` | Número ou porcentagem; informe só um. | `""` | `{minAvailable: 1}` |

### Agendamento

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `nodeSelector` | Restringe os nós em que o pod pode ser agendado. | `{}` | `{kubernetes.io/arch: amd64}` |
| `tolerations` | Permite agendar em nós com taints. | `[]` | `[{key: dedicated, operator: Exists}]` |
| `affinity` | Regras de afinidade e anti-afinidade. | `{}` | `{podAntiAffinity: …}` |

### Extras do pod

Todos aceitam templates, por exemplo `name: "{{ .Release.Name }}-mapfiles"`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `extraHosts` | Entradas extras no `/etc/hosts` do pod (`hostAliases`). | `[]` | `[{ip: 10.0.0.10, hostnames: [oracle.example.org]}]` |
| `extraEnv` | Variáveis de ambiente extras (lista de EnvVar; aceita `valueFrom`), lidas na inicialização. | `[]` | `[{name: MS_DEBUGLEVEL, value: "2"}]` |
| `extraEnvFrom` | Carrega todas as chaves de ConfigMaps/Secrets como variáveis. | `[]` | `[{configMapRef: {name: mapserver-env}}]` |
| `extraVolumes` | Volumes extras do pod (mapfiles em ConfigMaps e Secrets). | `[]` | `[{name: mapfiles, configMap: {name: mapas-mapfiles}}]` |
| `extraVolumeMounts` | Pontos de montagem extras no container. Monte mapfiles com `readOnly: true`. Um volume em `/tmp` substitui o `emptyDir` do chart. | `[]` | `[{name: mapfiles, mountPath: /var/lib/mapserver/maps, readOnly: true}]` |
| `extraInitContainers` | Init containers extras, com os defaults de securityContext do container. Com `restartPolicy: Always`, viram sidecars nativos (Kubernetes ≥ 1.29). | `[]` | `[{name: init, image: docker.io/library/busybox:1.38, command: [true]}]` |
| `extraContainers` | Containers extras no pod (sidecars). Imagens com USER root precisam de `securityContext.runAsUser` no item em Kubernetes puro. | `[]` | `[{name: sidecar, image: docker.io/library/busybox:1.38, command: [sleep, infinity]}]` |

### Filesystem somente leitura

O container roda com o filesystem da imagem somente leitura (`readOnlyRootFilesystem: true`, padrão da biblioteca `common`). A imagem só grava em `/tmp`, e o chart monta um `emptyDir` ali:

| Caminho | Conteúdo |
| :------ | :------- |
| `/tmp` | usuário virtual do `nss_wrapper` (o UID 1000 da imagem e o do OpenShift não estão no `/etc/passwd`) e o FIFO do log de erros do `start.sh` |

Para trocar o `emptyDir`, monte outro volume no mesmo caminho: o do chart é omitido.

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
helm install mapas <nome-do-repositorio>/mapserver -f tmp-values.yaml
```

Sidecars e init containers extras também recebem `readOnlyRootFilesystem: true` por padrão: monte um volume em cada caminho em que eles gravam.

## Contribuições

Abra uma issue ou um pull request em <https://github.com/nds-cprm/helm-charts>.
