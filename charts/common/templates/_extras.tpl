{{/*
=============================================================================
 Extensões do Pod e do container definidas pelo usuário
=============================================================================
Os helpers de lista (volumes, volumeMounts, env, envFrom) retornam só os itens
("- ..."), sem a chave, para o chart combinar com os próprios itens:

      volumes:
        - name: config
          configMap:
            name: minha-config
        {{- with (include "common.pod.extraVolumes" .) }}
        {{- . | nindent 8 }}
        {{- end }}

Todos os valores passam por "tpl", então podem referenciar o release:
  extraEnvFrom:
    - secretRef:
        name: "{{ .Release.Name }}-credenciais"

Herança (charts com vários componentes): com contexto em dict e o parâmetro
inherit: true, a lista da raiz (.Values.<chave>) vem antes da do componente,
sem itens repetidos. Vale para todos os helpers deste arquivo:

  {{- include "common.pod.extraVolumes" (dict "context" $ "component" "worker"
        "values" .Values.worker "inherit" true) }}
*/}}

{{/*
Uso interno: resolve a lista <key> dos values a partir dos parâmetros que o
helper público recebeu. Grava em "out" as chaves "root" (contexto raiz) e
"list" (a lista). Usa um dict de saída em vez de YAML para não alterar os
tipos dos valores numa ida e volta.
*/}}
{{- define "common.extras.resolve" -}}
{{- $p := .params }}{{- $root := $p }}{{- $values := dict }}{{- $list := list }}
{{- if hasKey $p "context" }}
{{- $root = $p.context }}
{{- $values = get $p "values" | default $root.Values }}
{{- $list = get $values .key | default list }}
{{- if get $p "inherit" }}
{{- $list = concat (get $root.Values .key | default list) $list | uniq }}
{{- end }}
{{- else }}
{{- $list = get $p.Values .key | default list }}
{{- end }}
{{- $_ := set .out "root" $root }}
{{- $_ := set .out "list" $list }}
{{- end }}

{{/*
hostAliases (entradas extras no /etc/hosts do Pod).
Values: <values>.extraHosts (lista de HostAlias: ip, hostnames).
Retorna o bloco completo, incluindo a chave "hostAliases:".
*/}}
{{- define "common.pod.hostAliases" -}}
{{- $r := dict }}{{- $_ := include "common.extras.resolve" (dict "params" . "key" "extraHosts" "out" $r) -}}
{{- with $r.list -}}
hostAliases:
  {{- include "common.tplvalues.render" (dict "value" . "context" $r.root) | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Itens de volumes extras. Values: <values>.extraVolumes (lista de Volume).
*/}}
{{- define "common.pod.extraVolumes" -}}
{{- $r := dict }}{{- $_ := include "common.extras.resolve" (dict "params" . "key" "extraVolumes" "out" $r) }}
{{- with $r.list }}
{{- include "common.tplvalues.render" (dict "value" . "context" $r.root) }}
{{- end }}
{{- end }}

{{/*
Itens de volumeMounts extras. Values: <values>.extraVolumeMounts (lista de VolumeMount).
*/}}
{{- define "common.container.extraVolumeMounts" -}}
{{- $r := dict }}{{- $_ := include "common.extras.resolve" (dict "params" . "key" "extraVolumeMounts" "out" $r) }}
{{- with $r.list }}
{{- include "common.tplvalues.render" (dict "value" . "context" $r.root) }}
{{- end }}
{{- end }}

{{/*
Itens de variáveis de ambiente extras. Values: <values>.extraEnv, lista de
EnvVar no formato do Kubernetes (aceita valueFrom de ConfigMap/Secret):

  extraEnv:
    - name: LOG_LEVEL
      value: debug
    - name: DB_PASSWORD
      valueFrom:
        secretKeyRef:
          name: db-credenciais
          key: password

Valores numéricos ou booleanos em "value" são convertidos para string, como o
Kubernetes exige.
*/}}
{{- define "common.container.extraEnv" -}}
{{- $r := dict }}{{- $_ := include "common.extras.resolve" (dict "params" . "key" "extraEnv" "out" $r) }}
{{- $env := list }}
{{- range $r.list }}
{{- if hasKey . "value" }}
{{- $env = append $env (merge (dict "value" (toString .value)) .) }}
{{- else }}
{{- $env = append $env . }}
{{- end }}
{{- end }}
{{- with $env }}
{{- include "common.tplvalues.render" (dict "value" . "context" $r.root) }}
{{- end }}
{{- end }}

{{/*
Itens de envFrom extras (carrega todas as chaves de ConfigMaps/Secrets como
variáveis de ambiente). Values: <values>.extraEnvFrom (lista de EnvFromSource):

  extraEnvFrom:
    - configMapRef:
        name: app-config
    - secretRef:
        name: app-secrets
      prefix: APP_
*/}}
{{- define "common.container.extraEnvFrom" -}}
{{- $r := dict }}{{- $_ := include "common.extras.resolve" (dict "params" . "key" "extraEnvFrom" "out" $r) }}
{{- with $r.list }}
{{- include "common.tplvalues.render" (dict "value" . "context" $r.root) }}
{{- end }}
{{- end }}

{{/*
Uso interno: renderiza uma lista de containers do usuário (resolvida por
common.extras.resolve), aplicando os defaults não-root de securityContext a
cada item. O securityContext do próprio item é combinado chave a chave com os
defaults (nunca com o do container principal), e a adaptação ao OpenShift
também vale. Parâmetros: root, list, key (para mensagens de erro).
*/}}
{{- define "common.extras.containers" -}}
{{- $root := .root }}{{- $key := .key }}{{- $items := list }}
{{- range $i, $c := .list }}
{{- if not (and (kindIs "map" $c) (get $c "name") (get $c "image")) }}
{{- fail (printf "%s[%d]: cada container precisa de name e image" $key $i) }}
{{- end }}
{{- $c = deepCopy $c }}
{{- $sc := include "common.securityContext.render" (dict "defaults" (include "common.securityContext.defaults.container" $root) "override" (get $c "securityContext") "root" $root) | fromYaml }}
{{- $_ := set $c "securityContext" $sc }}
{{- $items = append $items $c }}
{{- end }}
{{- with $items }}
{{- include "common.tplvalues.render" (dict "value" . "context" $root) }}
{{- end }}
{{- end }}

{{/*
Itens de init containers extras. Values: <values>.extraInitContainers (lista de
Container). Cada item recebe os defaults de securityContext do container
(allowPrivilegeEscalation: false, capabilities.drop [ALL],
readOnlyRootFilesystem: true), combinados com o securityContext do próprio
item. Monte volumes onde o container grava.

  initContainers:
    {{- with (include "common.pod.extraInitContainers" .) }}
    {{- . | nindent 8 }}
    {{- end }}

Parâmetro opcional (contexto em dict): valuesKey, para ler outra chave dos
values (ex.: "initContainers" no geoserver, que já usa esse nome). Vale também
para common.pod.extraContainers.

Sidecar nativo (Kubernetes >= 1.29): um item com restartPolicy: Always sobe
antes do container principal, fica rodando e termina depois dele. Use esta
forma em Jobs/CronJobs, onde um sidecar clássico impediria o fim do pod.
*/}}
{{- define "common.pod.extraInitContainers" -}}
{{- $key := "extraInitContainers" }}{{- if and (hasKey . "context") (get . "valuesKey") }}{{- $key = get . "valuesKey" }}{{- end }}
{{- $r := dict }}{{- $_ := include "common.extras.resolve" (dict "params" . "key" $key "out" $r) }}
{{- include "common.extras.containers" (dict "root" $r.root "list" $r.list "key" $key) }}
{{- end }}

{{/*
Itens de containers extras (sidecars clássicos, que sobem junto com o container
principal, sem garantia de ordem). Values: <values>.extraContainers (lista de
Container). Recebem os mesmos defaults de securityContext dos init containers.

  containers:
    - name: app
      ...
    {{- with (include "common.pod.extraContainers" .) }}
    {{- . | nindent 8 }}
    {{- end }}

Atenção: imagens cujo USER é root (busybox, por exemplo) não passam pelo
runAsNonRoot do Pod em Kubernetes puro. Informe runAsUser no securityContext do
item; no OpenShift ele é removido e a SCC atribui o UID.
*/}}
{{- define "common.pod.extraContainers" -}}
{{- $key := "extraContainers" }}{{- if and (hasKey . "context") (get . "valuesKey") }}{{- $key = get . "valuesKey" }}{{- end }}
{{- $r := dict }}{{- $_ := include "common.extras.resolve" (dict "params" . "key" $key "out" $r) }}
{{- include "common.extras.containers" (dict "root" $r.root "list" $r.list "key" $key) }}
{{- end }}

{{/*
Init container que espera uma dependência ficar disponível antes de o Pod
subir. Retorna um item de lista ("- name: ...").

Parâmetros (dict):
  context   contexto raiz (obrigatório)
  name      nome do init container (obrigatório)
  host/port espera uma conexão TCP (nc -z), ou
  url       espera uma resposta HTTP de sucesso (wget --spider)
  interval  segundos entre tentativas (padrão 2)
  timeout   segundos até desistir com erro (padrão 300; 0 = espera sem limite)
  image     imagem com sh, nc e wget (padrão docker.io/library/busybox:1.38)
  resources resources do container (padrão: requests 10m/16Mi, limits
            100m/32Mi; {} omite o bloco)
host, port e url passam por "tpl".

  initContainers:
    {{- include "common.initContainers.waitFor" (dict "context" $ "name" "wait-db"
          "host" (printf "%s-db" .Release.Name) "port" 5432) | nindent 8 }}

Roda como 65534 (nobody) com sistema de arquivos somente leitura; no OpenShift
runAsUser/runAsGroup são removidos e a SCC atribui o UID.
*/}}
{{- define "common.initContainers.waitFor" -}}
{{- $root := .context }}
{{- $name := required "common.initContainers.waitFor: informe name" .name }}
{{- $url := get . "url" | default "" }}
{{- $host := get . "host" | default "" }}
{{- $port := get . "port" | default "" | toString }}
{{- if and $url (or $host $port) }}
{{- fail (printf "common.initContainers.waitFor (%s): use url ou host/port, não os dois" $name) }}
{{- end }}
{{- if not (or $url (and $host $port)) }}
{{- fail (printf "common.initContainers.waitFor (%s): informe url ou host e port" $name) }}
{{- end }}
{{- $interval := 2 }}{{- if hasKey . "interval" }}{{- $interval = .interval }}{{- end }}
{{- $timeout := 300 }}{{- if hasKey . "timeout" }}{{- $timeout = .timeout }}{{- end }}
{{- $env := list (dict "name" "WAIT_INTERVAL" "value" (toString $interval)) (dict "name" "WAIT_TIMEOUT" "value" (toString $timeout)) }}
{{- $check := "" }}{{- $target := "" }}
{{- if $url }}
{{- $env = append $env (dict "name" "WAIT_URL" "value" (tpl $url $root)) }}
{{- $check = "wget -q --spider -T 5 \"$WAIT_URL\"" }}
{{- $target = "$WAIT_URL" }}
{{- else }}
{{- $env = concat $env (list (dict "name" "WAIT_HOST" "value" (tpl $host $root)) (dict "name" "WAIT_PORT" "value" (tpl $port $root))) }}
{{- $check = "nc -z -w 5 \"$WAIT_HOST\" \"$WAIT_PORT\"" }}
{{- $target = "$WAIT_HOST:$WAIT_PORT" }}
{{- end }}
{{- $script := printf `start=$(date +%%s)
until %s >/dev/null 2>&1; do
  if [ "$WAIT_TIMEOUT" -gt 0 ] && [ $(( $(date +%%s) - start )) -ge "$WAIT_TIMEOUT" ]; then
    echo "%s indisponível após ${WAIT_TIMEOUT}s" >&2
    exit 1
  fi
  echo "aguardando %s..."
  sleep "$WAIT_INTERVAL"
done
echo "%s disponível"
` $check $target $target $target }}
{{- $scDefaults := printf "%s\nrunAsNonRoot: true\nrunAsUser: 65534\nrunAsGroup: 65534" (include "common.securityContext.defaults.container" $root) }}
{{- $c := dict "name" $name "image" (include "common.images.globalRegistry" (dict "context" $root "image" (get . "image" | default "docker.io/library/busybox:1.38"))) "imagePullPolicy" "IfNotPresent" "command" (list "sh" "-c" $script) "env" $env }}
{{- $_ := set $c "securityContext" (include "common.securityContext.render" (dict "defaults" $scDefaults "override" dict "root" $root) | fromYaml) }}
{{- with (include "common.resources.auxiliary" (dict "params" .)) }}{{- $_ := set $c "resources" (fromYaml .) }}{{- end }}
{{- toYaml (list $c) }}
{{- end }}
