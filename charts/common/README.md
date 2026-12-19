# common

Biblioteca (`type: library`) de helpers compartilhados pelos charts deste repositório.
Não gera recursos sozinha. Cada chart a declara como dependência:

```yaml
dependencies:
  - name: common
    version: "^2.0.0"
    repository: file://../common
```

A faixa `^2.0.0` aceita qualquer 2.x (`>=2.0.0 <3.0.0`). Com a versão exata, ou com `~2.0.0` (só 2.0.x), uma versão nova da biblioteca quebraria o `helm dependency build` de todos os charts (o Helm confere a versão do chart local) e exigiria um bump em cada um. As versões 2.x só trazem mudanças aditivas (ver [Regras de evolução](#regras-de-evolução)), então a faixa é segura. Até a 2.0.1, os charts usavam `~2.0.0`; a 2.1.0 trocou a faixa em todos.

## Convenção de chamada

Todo helper aceita:

- o **contexto raiz**, em charts de um só componente: `include "common.names.fullname" .`
- um **dict**, em charts com vários componentes:
  `include "common.names.fullname" (dict "context" $ "component" "master" "values" .Values.master)`
  - `context`: contexto raiz (obrigatório)
  - `component`: sufixo do nome e label `app.kubernetes.io/component` (opcional)
  - `values`: bloco de values do componente (opcional, padrão `.Values`)

## Helpers

| Helper | Saída |
|---|---|
| `common.names.name` | nome do chart ou `nameOverride` |
| `common.names.fullname` | `<release>-<chart>[-<component>]`, respeita `fullnameOverride` |
| `common.names.chart` | valor do label `helm.sh/chart` |
| `common.names.serviceAccountName` | nome da ServiceAccount (`serviceAccount.create/name`); `name` aceita `tpl` (desde a 2.1.0) |
| `common.labels.standard` | labels padrão do Helm |
| `common.labels.version` | valor do label `app.kubernetes.io/version` (o `appVersion` ajustado às regras de label: `+` e caracteres inválidos viram `_`, até 63 caracteres) |
| `common.labels.matchLabels` | labels de seleção (**imutáveis** em Deployment/StatefulSet) |
| `common.labels.pod` | labels do template do Pod: os de seleção, `app.kubernetes.io/version`, `app.kubernetes.io/managed-by` e `podLabels` (com `tpl`, valores convertidos para string); chaves de `podLabels` iguais às anteriores são descartadas; sem `helm.sh/chart`, para um bump do chart não reiniciar os pods; parâmetro `podLabels` substitui o value |
| `common.images.image` | `[registry/]repository(:tag\|@digest)`; a tag padrão é o `appVersion`; falha com mensagem clara (citando o componente) sem `image.repository`. Use aspas em tags numéricas (`tag: "1.30"`): sem aspas o YAML lê `1.3` |
| `common.pod.imagePullSecrets` | bloco `imagePullSecrets`: junta os do chart ou componente com `global.imagePullSecrets`, sem repetir; aceita nomes ou objetos `{name}`; nomes com `tpl` |
| `common.pod.automountServiceAccountToken` | linha `automountServiceAccountToken` do Pod a partir do value de mesmo nome; padrão `false`; em componente, cai para o value da raiz; parâmetro `automount` substitui |
| `common.pod.scheduling` | `nodeSelector`, `affinity`, `tolerations`, `topologySpreadConstraints`, `priorityClassName` |
| `common.images.globalRegistry` | aplica `global.imageRegistry` a uma referência de imagem (string); usado por `common.images.image` e pelo busybox do `helm test` e do `waitFor` |
| `common.tplvalues.render` | renderiza um value aplicando `tpl` |
| `common.tplvalues.restricted` | renderiza uma string com `tpl` restrito: só referências a campos de `.Release`, `.Chart`, `.Values` e `.Capabilities`; funções e pipes são recusados (desde a 2.1.0) |
| `common.securityContext.pod` | securityContext do pod: defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`, combinados com `podSecurityContext` |
| `common.securityContext.container` | securityContext do container: defaults `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]` e `readOnlyRootFilesystem: true`, combinados com `securityContext` |
| `common.pod.writableVolumes` / `common.container.writableVolumeMounts` | `emptyDir` e montagens dos diretórios em que a imagem grava (parâmetro `dirs`), para o filesystem somente leitura; omite o diretório que `extraVolumeMounts` já monta. Ver [Diretórios graváveis](#diretórios-graváveis-filesystem-somente-leitura) |
| `common.annotations.checksum` | anotações `checksum/<arquivo>` com o sha256 de templates do chart (`files`), para fazer rollout quando um ConfigMap ou Secret muda |
| `common.compatibility.isOpenshift` | `"true"` se o cluster expõe `security.openshift.io/v1` |
| `common.pod.hostAliases` | bloco `hostAliases` a partir do value `extraHosts` |
| `common.pod.extraVolumes` | itens de `extraVolumes` |
| `common.container.extraVolumeMounts` | itens de `extraVolumeMounts` |
| `common.container.extraEnv` | itens de `extraEnv` (EnvVar; aceita `valueFrom` de ConfigMap/Secret; `value` convertido para string) |
| `common.container.extraEnvFrom` | itens de `extraEnvFrom` (`configMapRef`/`secretRef`) |
| `common.pod.extraInitContainers` | itens de `extraInitContainers`, com os defaults de securityContext do container |
| `common.pod.extraContainers` | itens de `extraContainers` (sidecars), com os defaults de securityContext do container |
| `common.container.probes` | `livenessProbe`, `readinessProbe` e `startupProbe` a partir dos values de mesmo nome, combinados com as probes padrão do chart (parâmetro `defaults`); ver [Probes](#probes) |
| `common.initContainers.waitFor` | init container que espera uma dependência por TCP (`host`/`port`) ou HTTP (`url`) |

Os fragmentos de Pod saem vazios quando não há valores. Use-os com `with` para não gerar linhas em branco:

```yaml
    spec:
      {{- with (include "common.pod.scheduling" .) }}
      {{- . | nindent 6 }}
      {{- end }}
```

Os helpers `extra*` retornam só os itens da lista, sem a chave, para que o chart possa combinar os próprios itens com os do usuário:

```yaml
      volumes:
        - name: config
          configMap:
            name: {{ include "common.names.fullname" . }}
        {{- with (include "common.pod.extraVolumes" .) }}
        {{- . | nindent 8 }}
        {{- end }}
      containers:
        - name: app
          {{- with (include "common.container.extraEnv" .) }}
          env:
            {{- . | nindent 12 }}
          {{- end }}
```

Todos os valores passam por `tpl`. Por exemplo, `secretRef: {name: "{{ .Release.Name }}-secrets"}` funciona.

O mesmo vale para os recursos completos e para a persistência: anotações (Service, ServiceAccount, Ingress, PVC), `ingress.className`, `ingress.hosts`, `ingress.tls` (hosts e `secretName`), `persistence.existingClaim`, `persistence.storageClass` e `persistence.labels`. Sem `{{` no valor, a saída é igual à de um `toYaml` simples.

### ServiceAccount do chart pai

Com `serviceAccount.name` em `tpl` (desde a 2.1.0), um subchart usa a ServiceAccount criada pelo chart pai sem repetir o nome literal (que depende do release). No values do pai:

```yaml
serviceAccount:          # do chart pai
  create: true
  name: '{{ .Release.Name }}-app'
nginx:                   # subchart
  serviceAccount:
    create: false
    name: '{{ .Release.Name }}-app'
```

O `tpl` de `serviceAccount.name` é **restrito** (`common.tplvalues.restricted`): cada `{{ }}` só pode ser uma referência a campo, como `{{ .Release.Name }}`, `{{ .Release.Namespace }}` ou `{{ .Values.x.y }}` (com ou sem `{{-`/`-}}`). Funções e pipes (`lookup`, `include`, `tpl`, `printf`, `|`...) são recusados com mensagem. O nome escolhe a identidade do pod, e um `lookup` (direto, ou por um `include` de `common.secrets.value`) leria objetos do cluster, como Secrets, com as permissões de quem executa o Helm. O valor de um campo entra como texto e não é processado de novo.

O `tpl` roda no contexto do subchart: `.Release` é o mesmo do pai, mas `.Values` e `.Chart` são os do subchart. Como os `define` são compartilhados entre o pai e os subcharts, todos os subcharts precisam embutir a `common` ≥ 2.1.0: um subchart com a 2.0.x pode sobrescrever o helper e usar o nome sem `tpl`.

### Herança entre componentes (`inherit`)

Em charts com vários componentes, o parâmetro `inherit: true` (com contexto em dict) coloca a lista da raiz (`.Values.<chave>`) antes da lista do componente, sem itens repetidos. Vale para todos os helpers `extra*`, `hostAliases` e containers:

```yaml
{{- include "common.pod.extraVolumes" (dict "context" $ "component" "master" "values" .Values.master "inherit" true) }}
```

## Probes

`common.container.probes` combina as probes padrão do chart (parâmetro `defaults`, dict ou string YAML) com os values `livenessProbe`, `readinessProbe` e `startupProbe`:

```yaml
{{- define "app.probes.defaults" -}}
livenessProbe:
  httpGet: {path: /, port: http}
readinessProbe:
  httpGet: {path: /, port: http}
{{- end }}

      containers:
        - name: app
          {{- with (include "common.container.probes" (dict "context" $ "defaults" (include "app.probes.defaults" .))) }}
          {{- . | nindent 10 }}
          {{- end }}
```

- Os campos do value (`initialDelaySeconds`, `periodSeconds`, `failureThreshold`...) substituem os do padrão, chave a chave.
- Um handler no value (`httpGet`, `tcpSocket`, `exec` ou `grpc`) do mesmo tipo do padrão é combinado com ele chave a chave: `readinessProbe.httpGet.path` sozinho mantém a porta do padrão. Um handler de outro tipo substitui o padrão inteiro, porque o merge do Helm somaria os dois e a API aceita um só.
- `enabled: false` omite a probe.
- Uma probe sem handler (sem padrão e sem handler no value) é omitida. Com `enabled: true` e sem handler, o render falha, assim como com dois handlers.
- Os valores passam por `tpl`.

Nos values do chart, declare as três chaves vazias (`livenessProbe: {}`) e documente o padrão em comentário.

## Init containers e sidecars

`common.pod.extraInitContainers` e `common.pod.extraContainers` leem `extraInitContainers` e `extraContainers` (listas de Container) e retornam os itens. Cada item precisa de `name` e `image` e recebe os defaults do container (`allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `readOnlyRootFilesystem: true`), combinados chave a chave com o `securityContext` do próprio item. O `securityContext` do container principal não é herdado. A adaptação ao OpenShift também vale.

- **Sidecar clássico** (`extraContainers`): sobe junto com o container principal, sem ordem garantida. Em Job ou CronJob, impede o pod de terminar.
- **Sidecar nativo** (Kubernetes ≥ 1.29): item de `extraInitContainers` com `restartPolicy: Always`. Sobe antes do principal, fica rodando e termina depois dele.
- **Imagens com USER root** (busybox, por exemplo) não passam no `runAsNonRoot` do Pod em Kubernetes puro. Informe `securityContext.runAsUser` no item. No OpenShift ele é removido e a SCC atribui o UID.
- **Values com outro nome:** o parâmetro `valuesKey` lê outra chave. Por exemplo, o geoserver usa `initContainers`: `(dict "context" $ "values" .Values.master "valuesKey" "initContainers" "inherit" true)`.

`common.initContainers.waitFor` gera um init container (busybox:1.38, UID 65534, sistema de arquivos somente leitura) que espera uma dependência:

```yaml
      initContainers:
        {{- include "common.initContainers.waitFor" (dict "context" $ "name" "wait-db"
              "host" (printf "%s-db" .Release.Name) "port" 5432) | nindent 8 }}
        {{- include "common.initContainers.waitFor" (dict "context" $ "name" "wait-api"
              "url" "http://{{ .Release.Name }}-api:8080/health" "timeout" 0) | nindent 8 }}
```

| Parâmetro | Padrão | Descrição |
|---|---|---|
| `name` | obrigatório | nome do init container |
| `host` + `port` | | espera conexão TCP (`nc -z`) |
| `url` | | espera resposta HTTP de sucesso (`wget --spider`); não combina com `host`/`port` |
| `interval` | `2` | segundos entre tentativas |
| `timeout` | `300` | segundos até falhar (exit 1); `0` espera sem limite |
| `image` | `docker.io/library/busybox:1.38` | imagem com `sh`, `nc` e `wget` |
| `resources` | requests `10m`/`16Mi`, limits `100m`/`32Mi` | resources do container; `{}` omite o bloco |

## Registry global (`global.imageRegistry`)

Com `global.imageRegistry`, todas as imagens montadas pela `common` passam a vir desse registry: `common.images.image` e o busybox do `helm test` e do `waitFor`. O caso de uso é um mirror ou proxy cache (Harbor, Nexus, `mirror.gcr.io`) ou o registry interno do OpenShift. O valor tem precedência sobre `image.registry`. Quando o `repository` já traz um registry (primeiro segmento com `.` ou `:`, ou `localhost`), esse registry é trocado:

| Referência | Com `global.imageRegistry: harbor.example.org/dockerhub` |
|---|---|
| `docker.io/nginx/nginx-unprivileged:1.30.9` | `harbor.example.org/dockerhub/nginx/nginx-unprivileged:1.30.9` |
| `docker.io/library/busybox:1.38` | `harbor.example.org/dockerhub/library/busybox:1.38` |
| `team/app` com `image.registry: registry.example.org:5000` | `harbor.example.org/dockerhub/team/app:<tag>` |

Imagens de `extraContainers`/`extraInitContainers` são strings livres e não mudam. Por ser `global`, o valor também vale para os subcharts. Se o mirror exigir credencial, informe `global.imagePullSecrets`. Os segredos são somados aos `imagePullSecrets` do chart, sem repetir, valem para os subcharts e também entram no pod do `helm test`.

## Segredos (`existingSecret`)

Contrato de values sugerido para um bloco com segredos:

```yaml
auth:
  existingSecret: ""       # Secret já existente (aceita tpl); o chart não cria nenhum
  existingSecretKeys: {}   # chave lógica -> chave no Secret existente, se forem diferentes
  password: ""             # usado quando o chart cria o Secret
```

| Helper | Saída |
|---|---|
| `common.secrets.name` | `existingSecret` (com `tpl`) ou `<fullname>[-component][-nameSuffix]` |
| `common.secrets.key` | chave mapeada em `existingSecretKeys` ou a própria chave |
| `common.secrets.value` | valor informado; senão, o já existente no cluster (`lookup`); senão, gerado (`generate: true`); senão, erro |
| `common.secret` | Secret completo (`entries`: lista de `{key, value, generate, length, description}`, mais `keep`); não gera nada com `existingSecret` |
| `common.secrets.envVar` | item de `env` com `secretKeyRef` (`optional` opcional) |

```yaml
# templates/secret.yaml
{{- include "common.secret" (dict "context" $ "nameSuffix" "auth"
      "existingSecret" .Values.auth.existingSecret
      "entries" (list (dict "key" "password" "value" .Values.auth.password "generate" true))) }}

# no container
{{- $secret := include "common.secrets.name" (dict "context" $ "nameSuffix" "auth" "existingSecret" .Values.auth.existingSecret) }}
{{- $key := include "common.secrets.key" (dict "key" "password" "existingSecret" .Values.auth.existingSecret "existingSecretKeys" .Values.auth.existingSecretKeys) }}
env:
  {{- include "common.secrets.envVar" (dict "name" "DB_PASSWORD" "secretName" $secret "key" $key) | nindent 2 }}
```

**Geração automática e GitOps.** A senha gerada é preservada entre upgrades porque o helper lê o Secret atual do cluster com `lookup`. Fora do cluster (`helm template`, Argo CD), o `lookup` retorna vazio e uma senha nova seria gerada a cada renderização. Por isso:

- a geração só acontece com `generate: true`, decidido pelo chart para cada chave;
- em GitOps, use `existingSecret` (com Sealed Secrets, External Secrets etc.) ou informe os valores.

Com `keep: true`, o Secret sobrevive ao `helm uninstall`, o que é útil para senhas geradas de bancos de dados. Alterações num `existingSecret` não disparam rollout, porque o checksum só enxerga templates do chart.

## Persistência (PVC)

Contrato de values (bloco `persistence` do chart ou do componente):

```yaml
persistence:
  enabled: false
  existingClaim: ""        # PVC já existente (aceita tpl); o chart não cria nenhum
  storageClass: ""         # "" = classe padrão do cluster; "-" = storageClassName: ""
  accessModes: [ReadWriteOnce]
  size: 8Gi                # obrigatório quando o chart cria o PVC
  volumeMode: ""           # opcional (Filesystem ou Block)
  volumeName: ""           # opcional: liga a um PV específico (sem storageClass, usa "")
  selector: {}             # opcional: seleciona PVs por label
  annotations: {}          # aceita tpl
  labels: {}
  keep: false              # helm.sh/resource-policy: keep (sobrevive ao uninstall)
  emptyDir: {}             # com enabled: false, opções do emptyDir (ex.: sizeLimit)
```

| Helper | Saída |
|---|---|
| `common.pvc` | PVC completo; nada com `enabled: false` ou `existingClaim` |
| `common.pvc.volume` | item de `volumes` (parâmetro `name`): PVC do chart, `existingClaim` ou `emptyDir` quando desabilitado. Com `statefulset: true`, não gera nada quando o volume vem do `volumeClaimTemplate` |
| `common.pvc.volumeClaimTemplate` | item de `volumeClaimTemplates` (parâmetro `name`); nada com `enabled: false` ou `existingClaim` |
| `common.pvc.claimName` | nome do PVC a montar (`existingClaim` ou o do chart) |

Todos aceitam o contexto raiz (lê `.Values.persistence`) ou um dict com `persistence` (outro bloco) e `nameSuffix` (sufixo do nome do PVC), além de `component`/`values`:

```yaml
# templates/pvc.yaml: dois volumes
{{- include "common.pvc" (dict "context" $ "nameSuffix" "data" "persistence" .Values.persistence.data) }}
---
{{- include "common.pvc" (dict "context" $ "nameSuffix" "cache" "persistence" .Values.persistence.cache) }}

# Deployment
      volumes:
        {{- include "common.pvc.volume" (dict "context" $ "name" "data" "nameSuffix" "data" "persistence" .Values.persistence.data) | nindent 8 }}

# StatefulSet: volume (existingClaim ou emptyDir) + volumeClaimTemplates
      {{- with (include "common.pvc.volume" (dict "context" $ "name" "data" "statefulset" true)) }}
      volumes:
        {{- . | nindent 8 }}
      {{- end }}
  ...
  {{- with (include "common.pvc.volumeClaimTemplate" (dict "context" $ "name" "data")) }}
  volumeClaimTemplates:
    {{- . | nindent 4 }}
  {{- end }}
```

Cuidados:

- **Trocar para `existingClaim` apaga o PVC criado pelo chart** no próximo upgrade (o Helm remove o recurso que deixou de ser renderizado), a menos que ele tenha `keep: true`. Para dados importantes, use `keep: true`.
- **`volumeClaimTemplates` é imutável.** Mudar `storageClass`, `size`, `accessModes` ou `annotations` depois da instalação faz o `helm upgrade` falhar. Os labels do template são só os de seleção, que não mudam entre versões do chart. PVCs de StatefulSet não são apagados no uninstall.
- **Aumentar `size`** de um PVC (fora de StatefulSet) funciona se a StorageClass permitir expansão. Os outros campos do spec são imutáveis.
- **Permissão de escrita:** com UID arbitrário (OpenShift), o volume precisa ser gravável pelo grupo 0 ou pelo `fsGroup` que a SCC atribui. Provisionadores que ignoram `fsGroup` (hostPath, NFS sem ajuste) podem exigir permissões no servidor.

## Rollout quando a configuração muda

Use `common.annotations.checksum` no template do Pod, no lugar do antigo `rollme: {{ randAlphaNum 5 }}`, que reiniciava os pods a cada upgrade:

```yaml
  template:
    metadata:
      annotations:
        {{- include "common.annotations.checksum" (dict "context" $ "files" (list "configmap.yaml" "secret.yaml")) | nindent 8 }}
```

O cálculo só cobre templates do próprio chart. ConfigMaps externos, ou criados pelo chart pai no caso de um subchart, não entram. Para esses, use `kubectl rollout restart` ou uma anotação em `podAnnotations`.

## securityContext e OpenShift

Nenhum container roda como root. Os helpers `common.securityContext.*` aplicam defaults seguros e combinam com os values chave a chave: cada chave informada substitui a do default inteira. Para adicionar uma capability, repita o `drop: [ALL]`.

Em OpenShift/OKD, `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions` são removidos, porque a SCC `restricted-v2` atribui um UID do range do namespace. Isso permite usar o mesmo values no minikube, onde pode ser preciso fixar `fsGroup`. O controle fica em `global.openshift.adaptSecurityContext`:

| Valor | Comportamento |
|---|---|
| `auto` (padrão) | adapta quando o cluster expõe a API `security.openshift.io/v1` |
| `force` | sempre adapta |
| `disabled` | nunca adapta |

Por ser `global`, o valor definido no chart pai também vale para os subcharts. Com `helm template` fora do cluster, use `--api-versions security.openshift.io/v1` ou `force`. O Argo CD já informa as APIs do cluster de destino.

`fsGroupChangePolicy: OnRootMismatch` faz parte dos defaults do pod. Com `fsGroup` (que no OpenShift a SCC sempre atribui), o kubelet ajusta dono e permissões de todos os arquivos do volume a cada montagem. Em volumes grandes, como o data dir do geoserver ou o assetstore do dspace, isso atrasa o início do pod. Com `OnRootMismatch`, o ajuste só acontece quando a raiz do volume não tem o grupo certo. Para voltar ao comportamento padrão, use `podSecurityContext.fsGroupChangePolicy: Always`. A adaptação ao OpenShift não remove o campo.

A imagem precisa ter `USER` numérico diferente de 0 (exigência do `runAsNonRoot` fora do OpenShift) e funcionar com UID arbitrário e grupo 0.

## Diretórios graváveis (filesystem somente leitura)

Desde a 2.0.0, o securityContext padrão do container tem `readOnlyRootFilesystem: true`. Vale para o container principal, para os init containers e sidecars do chart que usam `common.securityContext.container` e para os itens de `extraInitContainers`/`extraContainers`. Cada chart declara os diretórios em que a imagem grava (temporários, pid, socket, caches, logs em arquivo) e monta um `emptyDir` em cada um:

```yaml
{{- /* templates/_helpers.tpl */}}
{{- define "meuchart.writableDirs" -}}
- name: tmp
  mountPath: /tmp
- name: cache
  mountPath: /var/cache/app
  emptyDir: {sizeLimit: 1Gi}      # opcional; padrão {}
{{- end }}

{{- /* deployment.yaml */}}
{{- $rw := dict "context" $ "dirs" (include "meuchart.writableDirs" .) }}
      volumes:
        {{- with (include "common.pod.writableVolumes" $rw) }}
        {{- . | nindent 8 }}
        {{- end }}
        {{- with (include "common.pod.extraVolumes" .) }}
        {{- . | nindent 8 }}
        {{- end }}
  ...
          volumeMounts:
            {{- with (include "common.container.writableVolumeMounts" $rw) }}
            {{- . | nindent 12 }}
            {{- end }}
            {{- with (include "common.container.extraVolumeMounts" .) }}
            {{- . | nindent 12 }}
            {{- end }}
```

Em charts com vários componentes, passe também `component` e `values` (os helpers leem o `extraVolumeMounts` do componente). Os dois helpers precisam receber os mesmos parâmetros.

- **Substituição pelo usuário:** um item de `extraVolumeMounts` no mesmo `mountPath` (comparado depois do `tpl`, sem a barra final) tira o diretório dos dois helpers. Assim o usuário troca o `emptyDir` por um PVC ou por um `emptyDir` com `sizeLimit` sem gerar volume ou montagem repetidos, e values antigos que já montavam esses caminhos continuam valendo.
- **Os diretórios ficam nos templates, não nos values:** se ficassem em `extraVolumes`, quem redefinisse a lista apagaria os itens sem perceber (o Helm substitui listas inteiras), e o pod não subiria.
- **Como levantar os caminhos:** leia a configuração e o entrypoint da imagem e confira num pod rodando (`find / -xdev -newer /proc/1 -type f` depois de exercitar a aplicação). Teste com UID arbitrário e grupo 0. Não desligue `readOnlyRootFilesystem` para contornar um erro de escrita: monte um volume no caminho.
- **Conteúdo da imagem no caminho:** o `emptyDir` esconde o que a imagem tem ali. Se a aplicação precisa desses arquivos (os assets do frontend do dspace, por exemplo), um init container com a mesma imagem copia o conteúdo para o volume.

## Recursos completos

O template do chart fica com uma linha, por exemplo `{{- include "common.service" . }}`.

| Helper | Values lidos | Parâmetros extras (dict) |
|---|---|---|
| `common.serviceaccount` | `serviceAccount.{create,name,annotations,automount}` | — |
| `common.service` | `service.{type,port,nodePort,annotations}` (`port` obrigatório sem o parâmetro `ports`); opcionais `clusterIP`, `sessionAffinity`(`Config`), `internalTrafficPolicy`, `externalTrafficPolicy` (só NodePort/LoadBalancer), `loadBalancerClass`/`IP`/`SourceRanges`, `allocateLoadBalancerNodePorts` (só LoadBalancer), `ipFamilyPolicy`, `ipFamilies`, `publishNotReadyAddresses`. Campos que não se aplicam ao tipo são omitidos; o headless só recebe os de IP family e `publishNotReadyAddresses` | `ports`, `portName` (padrão `http`), `nameSuffix`, `headless`, `publishNotReadyAddresses` |
| `common.hpa` | `autoscaling.*`; `minReplicas` padrão 1; `maxReplicas` obrigatório e >= `minReplicas` | `kind` (padrão `Deployment`) |
| `common.ingress` | `ingress.{enabled,className,annotations,tls,hosts}`; cada path aceita `serviceName`/`servicePort`; host sem `paths` e path sem `path` usam `/`; falha se não houver porta (`servicePort` ou `service.port`) | `serviceName`, `servicePort` |
| `common.pvc` | `persistence.*` (ver [Persistência](#persistência-pvc)) | `persistence`, `nameSuffix` |
| `common.pdb` | `pdb.{enabled,minAvailable,maxUnavailable,unhealthyPodEvictionPolicy}`; sem limites usa `maxUnavailable: 1`; falha se `minAvailable` >= réplicas fixas | — |
| `common.testConnection` | `service.port` | `port`, `path`, `tcp` (`nc -z` em vez de `wget`, para portas que não falam HTTP), `image`, `resources` |

O pod de teste tem resources padrão (requests `10m`/`16Mi`, limits `100m`/`32Mi`; parâmetro `resources` substitui, `{}` omite), para ser aceito em namespaces com ResourceQuota e sem LimitRange. Ele usa os `imagePullSecrets` do chart, não monta o token da ServiceAccount e não leva `app.kubernetes.io/name`, para não casar com o selector do Service e do PDB (senão viraria endpoint do Service durante o teste). Em vez disso, usa `app.kubernetes.io/component: test`, ou `<componente>-test`.

### Portas: `containerPort`, `service.port` e o nome da porta

Convenção dos charts do repositório:

- **`containerPort`** (value): a porta em que a aplicação escuta no container. Depende da imagem (o nginx-unprivileged escuta na 8080).
- **`service.port`** (value): a porta exposta pelo Service. Pode ser diferente da do container (por exemplo, 80).
- **Nome da porta principal:** o container declara a porta com um nome, e o Service encaminha para esse nome (`targetPort: <nome>`), nunca para o número. O padrão é `http`. Quando a porta não fala HTTP, use o nome do protocolo (`tds`, `amqp`, `openwire`, `postgresql`...) e passe o mesmo nome ao `common.service` com `portName`. Probes também referenciam a porta pelo nome.
- **`helm test`:** em porta que não fala HTTP, use `common.testConnection` com `tcp: true`.

```yaml
# deployment.yaml
          ports:
            - name: tds
              containerPort: {{ .Values.containerPort }}
              protocol: TCP
# service.yaml
{{- include "common.service" (dict "context" $ "portName" "tds") }}
# tests/test-connection.yaml
{{- include "common.testConnection" (dict "context" $ "tcp" true) }}
```

Portas adicionais (métricas, console de administração) entram pelo parâmetro `ports` do `common.service`, cada uma com `name`, `port` e `targetPort`.

## Regras de evolução

- **Toda mudança passa pelo teste de saída de referência** em [tests/common](../../tests/common/README.md). Helper novo precisa ser usado no `fixture/` e, se tiver modos novos, ganhar um cenário.

- **Só mudanças aditivas.** O chart pai e os subcharts compartilham o mesmo espaço de nomes de `define`. Se o geoserver e o nginx embutirem versões diferentes da `common`, uma sobrescreve a outra. Para mudar o comportamento de um helper, crie um helper novo.
  - **Exceção na 2.0.0:** `readOnlyRootFilesystem: true` entrou nos defaults de `common.securityContext.container` (decisão do usuário). Um chart pai com a `common` ≥ 2.0.0 aplica esse default também aos subcharts que embutem a 1.x. Então o subchart precisa estar numa versão que monta os próprios diretórios graváveis: nginx ≥ 1.1.0, geonetwork ≥ 1.1.0, postgresql ≥ 1.1.0, dspace ≥ 1.1.0.
- **Nunca altere `common.labels.matchLabels`.** Isso quebra o `helm upgrade` de releases existentes.
- **Versão (SemVer, a partir da 1.0.0):** helper ou parâmetro novo sobe o minor; correção que não muda a saída para quem já usa sobe o patch. Remover ou mudar a saída de um helper quebraria os charts que dependem dele, então isso não deve acontecer (ver a regra das mudanças aditivas).
- Ao migrar um chart, compare a renderização antes e depois: o resultado deve ser idêntico.
