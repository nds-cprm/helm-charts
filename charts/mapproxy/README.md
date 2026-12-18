# Chart Helm do MapProxy

Este chart implanta o [MapProxy](https://mapproxy.org/) com a imagem [`ndscprm/mapproxy`](https://github.com/nds-cprm/mapproxy-oci). O MapProxy faz cache de serviços de mapas e publica as camadas em WMS, WMTS e TMS. A imagem traz o MapProxy 7, servido pelo uWSGI, sobre GDAL e Python.

A imagem fala **só o protocolo uwsgi**, não HTTP. O Service é sempre `ClusterIP` e não é exposto para fora do cluster. Um [proxy reverso](#proxy-reverso) com suporte a uwsgi (o chart `nginx` deste repositório, por exemplo) fica na frente, e é ele que recebe o Ingress ou a Route.

## Pré-requisitos

* Kubernetes 1.23 ou mais recente. Testado no minikube (namespace com Pod Security `restricted`) e preparado para o OpenShift/OKD (SCC `restricted-v2`).
* Um proxy reverso com suporte a uwsgi na frente (ver [Proxy reverso](#proxy-reverso)).

O container roda como não-root (`runAsNonRoot`, sem escalação de privilégio, sem capabilities, seccomp `RuntimeDefault`), com o filesystem da imagem somente leitura.

* **UID.** A imagem roda como `1000:0`, e o chart não fixa UID. Ela funciona com qualquer UID do grupo 0: no OpenShift/OKD, a SCC atribui o UID.
* **Cache gravável pelo grupo 0.** O MapProxy grava os tiles em `/var/lib/mapproxy/cache`. Num PVC que o grupo 0 não grava (Kubernetes puro, com um provisionador que cria o volume como `root`), use `podSecurityContext.fsGroup: 0`. Os arquivos criados ficam graváveis pelo grupo (`umask 002`), então réplicas e o seed com outros UIDs do grupo 0 compartilham o cache.

## Instalação

```bash
helm repo add <nome-do-repositorio> https://nds-cprm.github.io/helm-charts/
helm repo update
helm install tiles <nome-do-repositorio>/mapproxy -f my-values.yaml
```

A partir de uma cópia deste repositório:

```bash
helm dependency build charts/mapproxy
helm install tiles charts/mapproxy -f my-values.yaml
```

Sem `config.mapproxy` nem `config.existingConfigMap`, a imagem gera a configuração de exemplo do MapProxy num volume temporário. Ela serve **só para testes**: tem a página `/demo/` ligada e placeholders (`${server}`, `$layer`) que geram avisos no log. Ver [Configuração do MapProxy](#configuração-do-mapproxy).

Para mudar a configuração, passe um arquivo de values com `-f` (vale também no `helm upgrade`):

```bash
helm upgrade --install tiles <nome-do-repositorio>/mapproxy -f my-values.yaml
```

Para testar a instalação:

```bash
helm test tiles
```

O teste faz um ping no protocolo uwsgi pelo Service (`uwsgi --nagios`, da própria imagem), respondido por um worker do uWSGI.

Para desinstalar:

```bash
helm uninstall tiles
```

Com `persistence.keep: true` (padrão), o PVC `<fullname>` fica. Apague-o à parte, se for o caso.

## Proxy reverso

O proxy recebe HTTP e repassa os pedidos ao Service `<fullname>:8000` pelo protocolo uwsgi. Exemplo com o chart `nginx` deste repositório, no mesmo namespace, com um release `tiles` do mapproxy:

```nginx
# default.conf
server {
    listen 8080;
    server_tokens off;
    absolute_redirect off;

    location = /healthz { return 200 "ok\n"; }

    location / {
        include uwsgi_params;
        uwsgi_pass tiles-mapproxy:8000;
        # acima do harakiri (60 s) do uWSGI da imagem
        uwsgi_read_timeout 70s;
    }
}
```

```yaml
# proxy-values.yaml (chart nginx)
extraVolumes:
  - name: conf
    configMap:
      name: tiles-proxy-conf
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
    - host: tiles.example.org
```

```bash
kubectl create configmap tiles-proxy-conf --from-file=default.conf
helm install tiles-proxy <nome-do-repositorio>/nginx -f proxy-values.yaml
curl 'https://tiles.example.org/service?SERVICE=WMS&REQUEST=GetCapabilities'
```

As sondas do nginx vão para `/healthz`, que o próprio nginx responde. Com a sonda padrão em `/`, o nginx dependeria do MapProxy (que responde a página de boas-vindas) e seria reiniciado quando o MapProxy estivesse fora do ar.

O MapProxy monta as URLs dos capabilities a partir do pedido. Atrás de um terminador TLS, de um balanceador ou num subcaminho (`/mapproxy/`), veja "HTTPS, proxies e subcaminho" no [README da imagem](https://github.com/nds-cprm/mapproxy-oci#https-proxies-e-subcaminho): o nginx repassa `X-Forwarded-Proto`, `X-Forwarded-Host` e `X-Script-Name`. Para servir os tiles direto do PVC pelo nginx, sem passar pelo MapProxy, veja o exemplo `cache-file` do repositório da imagem; no Kubernetes, isso exige o nginx no mesmo pod ou um PVC `ReadWriteMany`.

### Acesso à porta uwsgi

No protocolo uwsgi, quem abre a porta define todas as variáveis do pedido, inclusive as variáveis "mágicas" do próprio uWSGI. Algumas carregam e executam outro código (`UWSGI_FILE=exec://<comando>` executa o comando no container, verificado em 18/12/2026 na imagem `7.0.0`), usam um arquivo do container como corpo do pedido (`UWSGI_POSTFILE`) ou mudam o ambiente do processo.

O chart sempre carrega, depois do `uwsgi.conf`, um segundo arquivo (`guard.ini`, no ConfigMap `<fullname>-config`, montado em `/etc/mapproxy-uwsgi`) que responde **403** a qualquer pedido com `UWSGI_FILE`, `UWSGI_SCRIPT`, `UWSGI_MODULE`, `UWSGI_CALLABLE`, `UWSGI_PYHOME`, `UWSGI_HOME`, `UWSGI_CHDIR`, `UWSGI_SETENV`, `UWSGI_POSTFILE`, `UWSGI_TOUCH_RELOAD`, `UWSGI_CACHE_GET` ou `UWSGI_APPID`, antes de chamar o MapProxy. O comando do container passa a ser `uwsgi --ini /var/lib/uwsgi/uwsgi.conf --ini /etc/mapproxy-uwsgi/guard.ini`. O bloqueio vale com o `uwsgi.conf` da imagem (inclusive na `7.0.0` publicada, que não tem a correção; a imagem já a traz a partir da `8.1.1`) e com um `uwsgi.conf` próprio ([uWSGI](#uwsgi)). `UWSGI_SCHEME`, que só muda o esquema das URLs geradas, continua aceita.

O nginx só envia as variáveis do `uwsgi_params` e as de `uwsgi_param`. Mesmo com o bloqueio, deixe só o proxy chegar na porta:

```yaml
networkPolicy:
  enabled: true
  from:
    - podSelector:
        matchLabels:
          app.kubernetes.io/instance: tiles-proxy
```

Com `networkPolicy.enabled`, só os pods de `networkPolicy.from` (e o do `helm test`) entram na porta uwsgi. A política depende de um CNI que aplique NetworkPolicy; o OpenShift aplica, e o minikube só com um CNI como o Calico.

## Configuração do MapProxy

O MapProxy lê o `mapproxy.yaml` do `HOME` do container (`/var/lib/mapproxy/config`). O chart monta ali, somente leitura, uma destas fontes:

* **`config.mapproxy`** (e `config.seed`): o conteúdo vai para o ConfigMap `<fullname>-config`, e uma mudança faz rollout dos pods. Os valores passam por `tpl`.
* **`config.existingConfigMap`**: um ConfigMap já existente, montado inteiro (com o `seed.yaml`, se houver [seed](#seed-do-cache)). Mudanças nele não reiniciam os pods: use `kubectl rollout restart deployment/<fullname>`. O nome não pode ser `<fullname>-config`, que é o do ConfigMap que o chart sempre cria (com o `guard.ini` do [uWSGI](#acesso-à-porta-uwsgi)): o Helm recusaria o ConfigMap externo ou, se ele fosse do próprio release, o sobrescreveria. O mesmo vale para `config.uwsgiFrom.configMap`.

O cache de tiles fica em `/var/lib/mapproxy/cache`, num volume do chart (PVC com `persistence.enabled`, senão `emptyDir`). A variável `MAPPROXY_CACHE_DIR` aponta para ele. **Aponte o `globals.cache.base_dir` para ela**: sem isso, o MapProxy tenta gravar o cache ao lado do `mapproxy.yaml`, que é somente leitura, e os pedidos de tiles falham.

O `mapproxy.yaml` lê variáveis de ambiente (`${NOME}`), que entram por `extraEnv` e `extraEnvFrom`: URLs das fontes, credenciais em Secrets etc.

```yaml
# my-values.yaml
config:
  mapproxy: |
    globals:
      cache:
        base_dir: ${MAPPROXY_CACHE_DIR}
    services:
      wms:
        srs: ['EPSG:3857', 'EPSG:4326', 'EPSG:4674']
        md:
          title: MapProxy
      wmts:
      tms:
        use_grid_names: true
    layers:
      - name: litoestratigrafia
        title: Unidades Litoestratigráficas 1:1.000.000 (SGB)
        sources: [litoestratigrafia_cache]
    caches:
      litoestratigrafia_cache:
        grids: [webmercator]
        sources: [sgb_wms]
        cache:
          type: file
          directory_layout: tms
          directory: ${MAPPROXY_CACHE_DIR}/litoestratigrafia/webmercator
    sources:
      sgb_wms:
        type: wms
        req:
          url: ${UPSTREAM_WMS_URL}
          layers: geosgb:litoestratigrafia_1m
          transparent: true
    grids:
      webmercator:
        base: GLOBAL_WEBMERCATOR
extraEnv:
  - name: UPSTREAM_WMS_URL
    value: https://geoservicos.sgb.gov.br/geoserver/ows?
persistence:
  enabled: true
  size: 10Gi
```

Para o mesmo conteúdo num ConfigMap externo:

```bash
kubectl create configmap tiles-config --from-file=mapproxy.yaml --from-file=seed.yaml
```

```yaml
config:
  existingConfigMap: tiles-config
```

### uWSGI

O `uwsgi.conf` da imagem é dimensionado para **2 CPUs e 4 GB de memória** (até 16 workers de 256 MB, `harakiri` de 60 s). Para outro tamanho de pod, use um `uwsgi.conf` próprio, a partir do da imagem (`/var/lib/uwsgi/uwsgi.conf`), montado no lugar do original:

* **`config.uwsgi`**: o conteúdo vai para o ConfigMap do chart, e uma mudança faz rollout. O render confere o `socket` na porta 8000.
* **`config.uwsgiFrom`**: um ConfigMap (`configMap`) ou Secret (`secret`) já existente, com o arquivo na chave `key` (padrão `uwsgi.conf`). Mudanças nele não reiniciam os pods: use `kubectl rollout restart deployment/<fullname>`.

Informe só uma das opções. Mantenha `socket = 0.0.0.0:8000`: o Service e o `healthcheck` da imagem usam essa porta. O [bloqueio das variáveis mágicas](#acesso-à-porta-uwsgi) continua valendo, porque o chart o carrega depois do seu arquivo. Variáveis como `UWSGI_PROCESSES` não sobrescrevem os valores do arquivo.

```bash
kubectl create secret generic tiles-uwsgi --from-file=uwsgi.conf
```

```yaml
config:
  uwsgiFrom:
    secret: tiles-uwsgi
```

```bash
kubectl run uwsgi-conf --rm -i --restart=Never --image=docker.io/ndscprm/mapproxy:8.1.1 \
  --command -- cat /var/lib/uwsgi/uwsgi.conf > uwsgi.conf
```

### Seed do cache

Com `seed.enabled`, o chart cria o CronJob `<fullname>-seed`, que roda `mapproxy-seed -f mapproxy.yaml -s seed.yaml -c <seed.concurrency> <seed.args>` no mesmo PVC do Deployment. Ele exige `persistence.enabled` e o `seed.yaml` (`config.seed` ou o `config.existingConfigMap`). O Job usa a imagem, a configuração, as variáveis, os volumes extras, o securityContext e o agendamento do Deployment, e fica fora do Service.

```yaml
config:
  mapproxy: |
    ...
  seed: |
    seeds:
      litoestratigrafia_brasil:
        caches: [litoestratigrafia_cache]
        grids: [webmercator]
        coverages: [brasil]
        levels:
          to: 8
        refresh_before:
          days: 30
    cleanups:
      litoestratigrafia_old_tiles:
        caches: [litoestratigrafia_cache]
        grids: [webmercator]
        remove_before:
          days: 14
        levels:
          from: 9
    coverages:
      brasil:
        srs: 'EPSG:4674'
        bbox: [-74.0, -34.0, -34.0, 6.0]
seed:
  enabled: true
  schedule: "0 3 * * 0"
  timeZone: America/Sao_Paulo
  args: ["--seed", "litoestratigrafia_brasil"]
```

Sem `--seed` nem `--cleanup` em `seed.args`, o `mapproxy-seed` roda todas as tarefas do `seed.yaml`. Para rodar agora, fora do agendamento:

```bash
kubectl create job --from=cronjob/tiles-mapproxy-seed tiles-seed-manual
kubectl logs -f job/tiles-seed-manual
```

Para contar os tiles antes, rode o `mapproxy-seed` com `--dry-run` no pod do MapProxy. Mantenha `seed.concurrency` baixo ao semear a partir de servidores de terceiros. Um pedido à origem que leva mais de 60 s é interrompido pelo `harakiri` do uWSGI (ver [uWSGI](#uwsgi)).

## Configuração

### Validação dos values

O chart traz um `values.schema.json`, que o Helm aplica no `install`, no `upgrade`, no `template` e no `lint`. Ele recusa, antes de criar qualquer recurso:

* a falta de `image.repository` ou `service.port`, e tipos ou valores inválidos (por exemplo `image.tag` numérico, `config.mapproxy` como mapa, `seed.concurrency: 0`, `extraEnv` como mapa);
* `service.type` diferente de `ClusterIP`;
* securityContext que a SCC `restricted-v2` do OpenShift/OKD (e o Pod Security `restricted`) barraria, no pod, no container e nos `extraInitContainers`/`extraContainers`: `privileged: true`, `allowPrivilegeEscalation: true`, `runAsNonRoot: false`, `runAsUser: 0`, capabilities adicionadas além de `NET_BIND_SERVICE` e seccomp diferente de `RuntimeDefault` ou `Localhost`.

O template recusa também:

* `config.existingConfigMap` junto com `config.mapproxy` ou `config.seed`, e `config.seed` sem `config.mapproxy`;
* `config.existingConfigMap` ou `config.uwsgiFrom.configMap` com o nome do ConfigMap do próprio chart (`<fullname>-config`);
* `config.uwsgi` sem `socket` na porta 8000, e mais de um de `config.uwsgi`, `config.uwsgiFrom.configMap` e `config.uwsgiFrom.secret`;
* `seed.enabled` sem `persistence.enabled` ou sem `seed.yaml`.

Chaves que o schema não conhece são aceitas (uso como subchart).

Os parâmetros estão agrupados por assunto. A coluna "Exemplo" usa a forma compacta do YAML (`{chave: valor}` para mapas e `[...]` para listas). O `values.yaml` traz outros exemplos comentados.

### Globais

Valem para todas as imagens e todos os pods do chart, inclusive o do seed e o do `helm test`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `global.openshift.adaptSecurityContext` | `auto`, `force` ou `disabled`. Em OpenShift/OKD, remove `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions`, que a SCC atribui. | `auto` | `force` |
| `global.imageRegistry` | Substitui o registry de todas as imagens do chart. Não altera `extraContainers`/`extraInitContainers`. | `""` | `harbor.example.org/dockerhub` |
| `global.imagePullSecrets` | Segredos de pull somados a `imagePullSecrets` (sem repetir), em todos os pods do chart. Nomes ou objetos `{name}`. | `[]` | `[mirror-cred]` |

### Imagem e nomes

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `image.repository` | Repositório da imagem. | `docker.io/ndscprm/mapproxy` | `registry.example.org/mapproxy` |
| `image.pullPolicy` | Política de pull (`IfNotPresent`, `Always`, `Never`). | `IfNotPresent` | `Always` |
| `image.tag` | Tag da imagem (em branco usa o `appVersion` do chart). Sempre entre aspas. A tag da versão é reconstruída toda semana; as datadas fixam um build. | `""` (`8.1.1`) | `"8.1.1-20261218"` |
| `imagePullSecrets` | Segredos para pull de um registro privado. | `[]` | `[{name: registry-cred}]` |
| `nameOverride` | Substitui o nome do chart nos recursos. | `""` | `tiles` |
| `fullnameOverride` | Substitui o nome completo dos recursos. | `""` | `mapproxy` |

### MapProxy

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `config.mapproxy` | Conteúdo do `mapproxy.yaml` (string, com `tpl`). Ver [Configuração do MapProxy](#configuração-do-mapproxy). | `""` | `\|` + o YAML |
| `config.seed` | Conteúdo do `seed.yaml` (string, com `tpl`). Exige `config.mapproxy`. | `""` | `\|` + o YAML |
| `config.existingConfigMap` | ConfigMap existente com o `mapproxy.yaml` (e o `seed.yaml`), montado inteiro. Aceita `tpl`. | `""` | `tiles-config` |
| `config.uwsgi` | `uwsgi.conf` próprio, no lugar do da imagem ([uWSGI](#uwsgi)). | `""` | `\|` + o arquivo |
| `config.uwsgiFrom.configMap`, `config.uwsgiFrom.secret` | ConfigMap ou Secret existente com o `uwsgi.conf` próprio (aceitam `tpl`; só um, e não junto com `config.uwsgi`). | `""` | `{secret: tiles-uwsgi}` |
| `config.uwsgiFrom.key` | Chave com o arquivo. | `""` (`uwsgi.conf`) | `uwsgi.ini` |
| `seed.enabled` | Cria o CronJob de seed ([Seed do cache](#seed-do-cache)). | `false` | `true` |
| `seed.schedule` | Agendamento (cron). | `@monthly` | `"0 3 * * 0"` |
| `seed.timeZone` | Fuso do agendamento. Vazio: o do kube-controller-manager. | `""` | `America/Sao_Paulo` |
| `seed.suspend` | Suspende o agendamento. | `false` | `true` |
| `seed.concurrency` | Processos simultâneos do `mapproxy-seed` (`-c`). | `1` | `2` |
| `seed.args` | Argumentos extras do `mapproxy-seed` (aceitam `tpl`). | `[]` | `[--seed, litoestratigrafia_brasil]` |
| `seed.concurrencyPolicy` | `Allow`, `Forbid` ou `Replace`. | `Forbid` | `Replace` |
| `seed.startingDeadlineSeconds` | Prazo para iniciar uma execução atrasada. | `300` | `3600` |
| `seed.successfulJobsHistoryLimit`, `seed.failedJobsHistoryLimit` | Jobs mantidos no histórico. | `3`, `3` | `1`, `5` |
| `seed.backoffLimit` | Novas tentativas de um Job que falhou. | `1` | `0` |
| `seed.activeDeadlineSeconds` | Tempo máximo de cada execução, em segundos. Vazio: sem limite. | `""` | `7200` |
| `seed.resources` | Recursos do Job. Vazio: os do Deployment. | `{}` | `{limits: {memory: 1Gi}}` |

### Pod e container

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `replicaCount` | Número de réplicas (ignorado com `autoscaling.enabled`). Com mais de uma, use um PVC `ReadWriteMany`. | `1` | `3` |
| `resources` | Requisições e limites de recursos do container. O `uwsgi.conf` da imagem é dimensionado para 2 CPUs e 4 GB. | `{}` | `{requests: {cpu: 250m, memory: 512Mi}, limits: {memory: 4Gi}}` |
| `podAnnotations` | Anotações do pod e do seed (aceitam `tpl`). | `{}` | `{example.org/owner: geo}` |
| `podLabels` | Labels extras do pod (aceitam `tpl`); as de seleção, `version` e `managed-by` não são substituídas. | `{}` | `{example.org/team: geo}` |
| `livenessProbe` | Combinada com o padrão (`exec healthcheck`, a cada 30 s), chave a chave. Outro handler substitui o padrão; `enabled: false` desliga. | `{}` | `{failureThreshold: 6}` |
| `readinessProbe` | Idem (padrão: `exec healthcheck`, a cada 10 s). | `{}` | `{periodSeconds: 15}` |
| `startupProbe` | Idem (padrão: `exec healthcheck`, a cada 5 s, até 1 min). | `{}` | `{failureThreshold: 24}` |

O `healthcheck` da imagem faz um ping no protocolo uwsgi à porta local, respondido por um worker: falha se nenhum worker estiver atendendo. Uma probe `tcpSocket` só veria a porta aberta pelo processo master.

### Segurança e ServiceAccount

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `podSecurityContext` | securityContext do pod (e do seed). Combinado com os defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`. Os campos `runAsUser`, `runAsGroup` e `fsGroup` são removidos no OpenShift/OKD. | `{}` | `{fsGroup: 0}` |
| `securityContext` | securityContext do container (vale também para o seed e o pod do `helm test`). Combinado com os defaults `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]` e `readOnlyRootFilesystem: true` (ver [Filesystem somente leitura](#filesystem-somente-leitura)). | `{}` | `{runAsGroup: 0}` |
| `serviceAccount.create` | Cria uma ServiceAccount própria. | `false` | `true` |
| `serviceAccount.name` | Nome da ServiceAccount (gerado a partir do fullname se vazio e `create: true`). | `""` | `mapproxy` |
| `serviceAccount.annotations` | Anotações da ServiceAccount. | `{}` | `{example.org/owner: geo}` |
| `automountServiceAccountToken` | Monta o token da ServiceAccount no pod. O MapProxy não chama a API do Kubernetes. | `false` | `true` |

### Service e NetworkPolicy

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `service.type` | Só `ClusterIP`: a porta uwsgi não sai do cluster. | `ClusterIP` | `ClusterIP` |
| `service.port` | Porta uwsgi do Service (para a porta `uwsgi` do container, 8000, fixa na imagem). | `8000` | `3031` |
| `service.annotations` | Anotações do Service (aceitam `tpl`). | `{}` | `{example.org/backend: uwsgi}` |
| `service.sessionAffinity`, `service.internalTrafficPolicy`, `service.clusterIP`, `service.ipFamilyPolicy`, `service.ipFamilies` | Opções do Service. | não definidas | `{sessionAffinity: ClientIP}` |
| `networkPolicy.enabled` | Cria uma NetworkPolicy que só libera a porta uwsgi para `networkPolicy.from` e para o pod do `helm test` ([Acesso à porta uwsgi](#acesso-à-porta-uwsgi)). | `false` | `true` |
| `networkPolicy.from` | Lista de `NetworkPolicyPeer` (aceita `tpl`). | `[]` | `[{podSelector: {matchLabels: {app.kubernetes.io/instance: tiles-proxy}}}]` |

### Persistência

Cache de tiles, montado em `/var/lib/mapproxy/cache` (`MAPPROXY_CACHE_DIR`). Sem `enabled`, um `emptyDir`: o cache é perdido quando o pod é recriado e não é compartilhado entre réplicas.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `persistence.enabled` | Monta o PVC `<fullname>` (ou `existingClaim`). | `false` | `true` |
| `persistence.existingClaim` | PVC já existente (aceita `tpl`); o chart não cria nenhum. | `""` | `tiles-cache` |
| `persistence.storageClass` | StorageClass. `""` usa a padrão do cluster; `"-"` gera `storageClassName: ""` (só PVs pré-criados). | `""` | `nfs-client` |
| `persistence.accessModes` | Modos de acesso. `ReadWriteMany` permite várias réplicas e o seed em outro nó. | `[ReadWriteMany]` | `[ReadWriteOnce]` |
| `persistence.size` | Tamanho do PVC. | `10Gi` | `50Gi` |
| `persistence.volumeName` | PV específico. | `""` | `tiles-pv` |
| `persistence.annotations`, `persistence.labels` | Anotações e labels do PVC. | `{}` | `{example.org/backup: "false"}` |
| `persistence.keep` | Mantém o PVC no `helm uninstall` (e ao trocar para `existingClaim`). | `true` | `false` |
| `persistence.emptyDir` | Opções do `emptyDir` usado sem `enabled`. | `{}` | `{sizeLimit: 2Gi}` |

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

Valem também para o seed.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `nodeSelector` | Restringe os nós em que o pod pode ser agendado. | `{}` | `{kubernetes.io/arch: amd64}` |
| `tolerations` | Permite agendar em nós com taints. | `[]` | `[{key: dedicated, operator: Exists}]` |
| `affinity` | Regras de afinidade e anti-afinidade. | `{}` | `{podAntiAffinity: …}` |

### Extras do pod

Todos aceitam templates, por exemplo `name: "{{ .Release.Name }}-coverages"`. Valem também para o seed, exceto `extraInitContainers` e `extraContainers`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `extraHosts` | Entradas extras no `/etc/hosts` do pod (`hostAliases`). | `[]` | `[{ip: 10.0.0.10, hostnames: [wms.example.org]}]` |
| `extraEnv` | Variáveis de ambiente extras (lista de EnvVar; aceita `valueFrom`), lidas pelo `mapproxy.yaml` (`${NOME}`). | `[]` | `[{name: UPSTREAM_WMS_URL, value: "https://wms.example.org/ows?"}]` |
| `extraEnvFrom` | Carrega todas as chaves de ConfigMaps/Secrets como variáveis. | `[]` | `[{secretRef: {name: mapproxy-sources}}]` |
| `extraVolumes` | Volumes extras do pod. | `[]` | `[{name: coverages, configMap: {name: tiles-coverages}}]` |
| `extraVolumeMounts` | Pontos de montagem extras no container. Um volume em `/tmp` substitui o `emptyDir` do chart. | `[]` | `[{name: coverages, mountPath: /var/lib/mapproxy/coverages, readOnly: true}]` |
| `extraInitContainers` | Init containers extras, com os defaults de securityContext do container. Com `restartPolicy: Always`, viram sidecars nativos (Kubernetes ≥ 1.29). | `[]` | `[{name: init, image: docker.io/library/busybox:1.38, command: [true]}]` |
| `extraContainers` | Containers extras no pod (sidecars). Imagens com USER root precisam de `securityContext.runAsUser` no item em Kubernetes puro. | `[]` | `[{name: sidecar, image: docker.io/library/busybox:1.38, command: [sleep, infinity]}]` |

### Filesystem somente leitura

O container roda com o filesystem da imagem somente leitura (`readOnlyRootFilesystem: true`, padrão da biblioteca `common`). Além do cache (`/var/lib/mapproxy/cache`, ver [Persistência](#persistência)), a imagem grava nestes caminhos, e o chart monta um `emptyDir` em cada um:

| Caminho | Conteúdo |
| :------ | :------- |
| `/tmp` | usuário virtual do `nss_wrapper` (o UID 1000 da imagem e o do OpenShift não estão no `/etc/passwd`) e corpos de POST acima de 64 KB |
| `/var/lib/mapproxy/config` | só sem `config.mapproxy` e sem `config.existingConfigMap`: a configuração de exemplo, gerada pela imagem (só para testes) |

Para trocar um `emptyDir`, monte outro volume no mesmo caminho: o do chart é omitido.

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
helm install tiles <nome-do-repositorio>/mapproxy -f my-values.yaml -f tmp-values.yaml
```

Sidecars e init containers extras também recebem `readOnlyRootFilesystem: true` por padrão: monte um volume em cada caminho em que eles gravam.

## Contribuições

Abra uma issue ou um pull request em <https://github.com/nds-cprm/helm-charts>.
