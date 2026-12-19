{{/*
Apelidos para a common. Os nomes dos recursos são os da 1.x: <fullname>-master
e <fullname>-slave (fullname cortado em 56/57 caracteres, como antes), PVCs
<fullname>-data e <fullname>-cache. O selector (name, instance e component)
também é o mesmo.
*/}}
{{- define "geoserver.name" -}}
{{- include "common.names.name" . }}
{{- end }}

{{- define "geoserver.fullname" -}}
{{- include "common.names.fullname" . }}
{{- end }}

{{- define "geoserver.chart" -}}
{{- include "common.names.chart" . }}
{{- end }}

{{- define "geoserver.labels" -}}
{{- include "common.labels.standard" . }}
{{- end }}

{{- define "geoserver.selectorLabels" -}}
{{- include "common.labels.matchLabels" . }}
{{- end }}

{{- define "geoserver.serviceAccountName" -}}
{{- include "common.names.serviceAccountName" . }}
{{- end }}

{{- define "geoserver.master.fullname" -}}
{{- printf "%s-master" (include "common.names.fullname" . | trunc 56) }}
{{- end }}

{{- define "geoserver.slave.fullname" -}}
{{- printf "%s-slave" (include "common.names.fullname" . | trunc 57) }}
{{- end }}

{{/*
Imagem: tag padrão <appVersion>-java17 (as tags da imagem trazem a versão do
Java; a tag sem sufixo é a do último build publicado, de qualquer Java).
Parâmetros: context.
*/}}
{{- define "geoserver.image" -}}
{{- $img := deepCopy .Values.image }}
{{- if not (or $img.tag $img.digest) }}
{{- $_ := set $img "tag" (printf "%s-java17" .Chart.AppVersion) }}
{{- end }}
{{- include "common.images.image" (dict "context" . "image" $img) }}
{{- end }}

{{/*
Persistência efetiva: com cluster.enabled, os PVCs de dados e de cache são
sempre criados (o slave copia o diretório de dados do master e todos usam o
mesmo cache do GeoWebCache), como na 1.x.
*/}}
{{- define "geoserver.persistence.data" -}}
{{- $p := deepCopy .Values.persistence.data }}
{{- if .Values.cluster.enabled }}{{- $_ := set $p "enabled" true }}{{- end }}
{{- toYaml (omit $p "mountPath") }}
{{- end }}

{{- define "geoserver.persistence.cache" -}}
{{- $p := deepCopy .Values.persistence.cache }}
{{- if .Values.cluster.enabled }}{{- $_ := set $p "enabled" true }}{{- end }}
{{- toYaml (omit $p "mountPath") }}
{{- end }}

{{/*
URLs e caminhos de contexto. Sem cluster, o master atende em /geoserver; com
cluster, o master (administração) em /geoserver-admin e os slaves (público)
em /geoserver.
*/}}
{{- define "geoserver.url" -}}
{{- printf "http%s://%s" (ternary "" "s" (empty .Values.ingress.host.tlsSecretName)) (tpl (toString .Values.ingress.host.name) .) }}
{{- end -}}

{{- define "geoserver.master.contextPath" -}}
{{- .Values.master.config.contextPath | default (ternary "/geoserver-admin" "/geoserver" .Values.cluster.enabled) }}
{{- end -}}

{{- define "geoserver.slave.contextPath" -}}
{{- if .Values.cluster.enabled -}}
{{- $path := .Values.slave.config.contextPath | default "/geoserver" }}
{{- if eq $path (include "geoserver.master.contextPath" .) -}}
{{- fail (printf "master.config.contextPath e slave.config.contextPath não podem ser iguais (%s)" $path) -}}
{{- end -}}
{{- $path }}
{{- end -}}
{{- end -}}

{{/* Contexto público: o dos slaves com cluster, senão o do master */}}
{{- define "geoserver.publicContextPath" -}}
{{- if .Values.cluster.enabled }}{{ include "geoserver.slave.contextPath" . }}{{ else }}{{ include "geoserver.master.contextPath" . }}{{ end }}
{{- end -}}

{{- define "geoserver.master.proxyBaseURL" -}}
{{- .Values.master.config.proxyBaseURL | default (printf "%s%s" (include "geoserver.url" .) (include "geoserver.master.contextPath" .)) }}
{{- end -}}

{{- define "geoserver.slave.proxyBaseURL" -}}
{{- .Values.slave.config.proxyBaseURL | default (printf "%s%s" (include "geoserver.url" .) (include "geoserver.slave.contextPath" .)) }}
{{- end -}}

{{/* Broker do JMS Cluster: o ActiveMQ do subchart, se brokerURL não for informado */}}
{{- define "geoserver.cluster.brokerURL" -}}
{{- if .Values.cluster.enabled -}}
{{- $port := dig "service" "openwirePort" 61616 (.Values.activemq | default dict) }}
{{- .Values.cluster.brokerURL | default (printf "tcp://%s:%v" (include "activemq.fullname" .Subcharts.activemq) $port) }}
{{- end -}}
{{- end -}}

{{/*
Init container que espera a porta do broker antes do GeoServer: sem isso, um
pod que sobe antes do ActiveMQ esgota as tentativas de registro
(slave.config.cluster.connection.retry) e fica sem replicação até ser
recriado. Só com o broker do subchart ou uma brokerURL tcp://, nio:// ou
ssl://host:porta (com failover:, o próprio cliente reconecta). Parâmetros:
context.
*/}}
{{- define "geoserver.cluster.waitForBroker" -}}
{{- $root := . }}
{{- with .Values.cluster }}
{{- if and .enabled (not .embeddedBroker) .waitForBroker.enabled }}
{{- $url := include "geoserver.cluster.brokerURL" $root }}
{{- $m := regexFind "^(tcp|nio|ssl)://[^:/?]+:[0-9]+" $url }}
{{- if $m }}
{{- $hp := regexReplaceAll "^[a-z]+://" $m "" | splitList ":" }}
{{- include "common.initContainers.waitFor" (dict "context" $root "name" "wait-for-broker" "host" (index $hp 0) "port" (index $hp 1 | int) "timeout" .waitForBroker.timeout) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/* Nome do ConfigMap com o default.conf e o index.html do nginx (o subchart o monta por extraVolumes) */}}
{{- define "geoserver.nginx.configMapName" -}}
{{- printf "%s-geoserver-nginx" .Release.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Configuração de um componente: o config da raiz (comum ao master e aos slaves)
com o <componente>.config por cima, chave a chave. Ao contrário do merge do
Helm, false, "" e 0 do componente também valem; listas são trocadas inteiras.
Parâmetros: context, component. Saída em YAML (use fromYaml).
*/}}
{{- define "geoserver.config" -}}
{{- $root := .context }}
{{- $base := $root.Values.config | default dict }}
{{- $over := (get $root.Values .component).config | default dict }}
{{- include "geoserver.config.merge" (dict "base" $base "over" $over) }}
{{- end }}
{{- define "geoserver.config.merge" -}}
{{- $out := deepCopy (.base | default dict) }}
{{- range $k, $v := (.over | default dict) }}
{{- if and (kindIs "map" $v) (kindIs "map" (get $out $k)) }}
{{- $_ := set $out $k (include "geoserver.config.merge" (dict "base" (get $out $k) "over" $v) | fromYaml) }}
{{- else }}
{{- $_ := set $out $k $v }}
{{- end }}
{{- end }}
{{- toYaml $out }}
{{- end }}

{{/*
Variáveis do GeoServer de um componente (master ou slave), lidas pelo
entrypoint da imagem. Parâmetros: context, component.
*/}}
{{- define "geoserver.configData" -}}
{{- $root := .context }}{{- $component := .component }}
{{- $v := get $root.Values $component }}
{{- $c := include "geoserver.config" (dict "context" $root "component" $component) | fromYaml }}
{{- $isMaster := eq $component "master" }}
# Diretórios
GEOSERVER_DATA_DIR: {{ $root.Values.persistence.data.mountPath | quote }}
{{- if (include "geoserver.persistence.cache" $root | fromYaml).enabled }}
GEOWEBCACHE_CACHE_DIR: {{ $root.Values.persistence.cache.mountPath | quote }}
{{- end }}
{{- with $c.jvm }}
{{- if .JAVA_OPTS }}
JAVA_OPTS: {{ .JAVA_OPTS | quote }}
{{- end }}
{{- if .CATALINA_OPTS }}
CATALINA_OPTS: {{ .CATALINA_OPTS | quote }}
{{- end }}
{{- if .GEOSERVER_OPTS }}
GEOSERVER_OPTS: {{ .GEOSERVER_OPTS | quote }}
{{- end }}
{{- end }}
{{- if or $c.proxyBaseURL $root.Values.ingress.enabled }}
# Proxy Base URL (proxyBaseURL ou, com o Ingress do chart, a URL dele)
PROXY_BASE_URL: {{ include (printf "geoserver.%s.proxyBaseURL" $component) $root | quote }}
{{- end }}
GEOSERVER_CONTEXT_PATH: {{ include (printf "geoserver.%s.contextPath" $component) $root | quote }}
GEOSERVER_CONSOLE_DISABLED: {{ $c.console.disabled | toString | lower | quote }}
# CSRF (com o Ingress do chart, o host dele entra na whitelist)
GEOSERVER_CSRF_DISABLED: {{ $c.csrf.disabled | toString | lower | quote }}
{{- if not $c.csrf.disabled }}
{{- $whitelist := $c.csrf.whitelist | default list }}
{{- if and $root.Values.ingress.enabled $root.Values.ingress.host.name }}
{{- $whitelist = prepend $whitelist (tpl (toString $root.Values.ingress.host.name) $root) | uniq }}
{{- end }}
{{- with $whitelist }}
GEOSERVER_CSRF_WHITELIST: {{ join "," . | quote }}
{{- end }}
{{- end }}
GEOSERVER_DISABLE_MARLIN: {{ $c.marlinRenderer.disabled | toString | lower | quote }}
{{- if (include "geoserver.appSchema.secretName" (dict "context" $root "component" $component)) }}
GEOSERVER_APPSCHEMA_PROPERTIES_FILE: "/etc/geoserver/app-schema/app-schema.properties"
{{- end }}
# CORS: "*", lista de origens ou vazio (sem filtro). Com uma lista e o Ingress
# do chart, o host dele entra (http e https), para a interface atrás de TLS.
GEOSERVER_CORS_ALLOWED_ORIGINS: {{ include "geoserver.cors.origins" (dict "context" $root "component" $component) | quote }}
{{- if $root.Values.cluster.enabled }}
# JMS Cluster: o cluster.properties vem do ConfigMap montado em
# /etc/geoserver/cluster e é copiado a cada início para este diretório
# (o GeoServer reescreve o arquivo).
CLUSTER_CONFIG_DIR: {{ include "geoserver.clusterConfigDir" $root | quote }}
{{- end }}
{{- end }}

{{- define "geoserver.clusterConfigDir" -}}
/srv/geoserver/cluster
{{- end }}

{{/* Onde a imagem lê o cluster.properties montado (CLUSTER_CONFIG_SOURCE_DIR) */}}
{{- define "geoserver.clusterConfigSourceDir" -}}
/etc/geoserver/cluster
{{- end }}

{{/*
ConfigMap com o cluster.properties de um componente: o existente
(cluster.existingConfigMap.<componente>, com tpl) ou o do chart
(<fullname>-<componente>-cluster). Parâmetros: context, component.
*/}}
{{- define "geoserver.cluster.configMapName" -}}
{{- $root := .context }}
{{- $existing := get ($root.Values.cluster.existingConfigMap | default dict) .component }}
{{- if $existing }}
{{- tpl (toString $existing) $root }}
{{- else }}
{{- printf "%s-cluster" (include (printf "geoserver.%s.fullname" .component) $root) | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{/*
cluster.properties de um componente, a partir dos values cluster.* (e
slave.config.cluster.connection). Parâmetros: context, component.
*/}}
{{- define "geoserver.cluster.properties" -}}
{{- $root := .context }}
{{- $isMaster := eq .component "master" }}
{{- $c := (get $root.Values .component).config }}
{{- with $root.Values.cluster }}
# Gerado pelo chart a partir dos values cluster.*
toggleMaster={{ $isMaster }}
toggleSlave={{ not $isMaster }}
readOnly={{ ternary "disabled" (ternary "enabled" "disabled" .readOnly) $isMaster }}
durable={{ .durable }}
embeddedBroker={{ ternary "enabled" "disabled" .embeddedBroker }}
brokerURL={{ if not .embeddedBroker }}{{ include "geoserver.cluster.brokerURL" $root }}{{ end }}
topicName=VirtualTopic.geoserver
{{- if $isMaster }}
connection=disabled
connection.retry=10
connection.maxwait=500
{{- else }}
{{- with $c.cluster.connection }}
connection={{ ternary "enabled" "disabled" .enabled }}
connection.retry={{ .retry }}
connection.maxwait={{ .maxWait }}
{{- end }}
{{- end }}
xbeanURL=./broker.xml
embeddedBrokerProperties=embedded-broker.properties
group=geoserver-cluster
{{- end }}
{{- end }}

{{/* ConfigMap do cluster.properties de um componente (sem existingConfigMap) */}}
{{- define "geoserver.cluster.configMap" -}}
{{- $root := .context }}
{{- if and $root.Values.cluster.enabled (not (get ($root.Values.cluster.existingConfigMap | default dict) .component)) }}
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "geoserver.cluster.configMapName" . }}
  labels:
    {{- include "common.labels.standard" (dict "context" $root "component" .component) | nindent 4 }}
data:
  cluster.properties: |
    {{- include "geoserver.cluster.properties" . | trim | nindent 4 }}
{{- end }}
{{- end }}

{{/* Volume e montagem do ConfigMap do cluster.properties. Parâmetros: context, component */}}
{{/*
App-Schema: Secret existente (config.appSchema.existingSecret, da raiz ou do
componente) com a chave app-schema.properties (os ${...} dos mapeamentos, como
as senhas dos bancos de origem), montado em /etc/geoserver/app-schema.
Parâmetros: context, component.
*/}}
{{- define "geoserver.appSchema.secretName" -}}
{{- $c := include "geoserver.config" . | fromYaml }}
{{- tpl (toString (dig "appSchema" "existingSecret" "" $c)) .context }}
{{- end }}
{{- define "geoserver.appSchema.volume" -}}
{{- with (include "geoserver.appSchema.secretName" .) -}}
- name: app-schema
  secret:
    secretName: {{ . }}
    items:
      - key: app-schema.properties
        path: app-schema.properties
{{- end }}
{{- end }}
{{- define "geoserver.appSchema.volumeMount" -}}
{{- if (include "geoserver.appSchema.secretName" .) -}}
- name: app-schema
  mountPath: /etc/geoserver/app-schema
  readOnly: true
{{- end }}
{{- end }}

{{- define "geoserver.cluster.volume" -}}
{{- if .context.Values.cluster.enabled -}}
- name: cluster-source
  configMap:
    name: {{ include "geoserver.cluster.configMapName" . }}
{{- end }}
{{- end }}
{{- define "geoserver.cluster.volumeMount" -}}
{{- if .context.Values.cluster.enabled -}}
- name: cluster-source
  mountPath: {{ include "geoserver.clusterConfigSourceDir" .context }}
  readOnly: true
{{- end }}
{{- end }}

{{/*
Diretórios graváveis da imagem com o filesystem somente leitura (padrão da
common): emptyDir em cada um. O diretório de dados e o cache têm volumes
próprios (PVC ou emptyDir). conf/Catalina recebe o contexto e o web.xml que o
entrypoint gera a cada início; temp guarda o banco EPSG do GeoTools.
*/}}
{{- define "geoserver.writableDirs" -}}
- name: tmp
  mountPath: /tmp
- name: tomcat-conf-catalina
  mountPath: /usr/local/tomcat/conf/Catalina
- name: tomcat-logs
  mountPath: /usr/local/tomcat/logs
- name: tomcat-temp
  mountPath: /usr/local/tomcat/temp
- name: tomcat-work
  mountPath: /usr/local/tomcat/work
{{- if .Values.cluster.enabled }}
- name: cluster-config
  mountPath: {{ include "geoserver.clusterConfigDir" . }}
{{- end }}
{{- end }}

{{/*
Probes padrão: index.html estático da aplicação (responde também com a
interface desligada, não cria sessão HTTP e não consulta o catálogo). O
Tomcat só abre a porta depois de carregar o GeoServer. Startup: até 10 min.
Parâmetros: context, component.
*/}}
{{- define "geoserver.probes.defaults" -}}
{{- $path := printf "%s/index.html" (include (printf "geoserver.%s.contextPath" .component) .context) }}
startupProbe:
  httpGet:
    path: {{ $path }}
    port: http
  periodSeconds: 10
  timeoutSeconds: 5
  failureThreshold: 60
livenessProbe:
  httpGet:
    path: {{ $path }}
    port: http
  periodSeconds: 30
  timeoutSeconds: 5
  failureThreshold: 3
readinessProbe:
  httpGet:
    path: {{ $path }}
    port: http
  periodSeconds: 10
  timeoutSeconds: 5
  failureThreshold: 3
{{- end }}

{{/*
Values da 1.x que mudaram de nome ou saíram: recusados com mensagem, em vez de
ignorados em silêncio.
*/}}
{{/*
Origens do CORS de um componente, separadas por vírgula: os valores de
config.cors.allowedOrigins (com tpl) e, se houver uma lista sem "*" e o Ingress
do chart estiver ligado, o host dele em https e http. Parâmetros: context, component.
*/}}
{{- define "geoserver.cors.origins" -}}
{{- $root := .context }}
{{- $origins := list }}
{{- $c := include "geoserver.config" (dict "context" $root "component" .component) | fromYaml }}
{{- range (dig "cors" "allowedOrigins" list $c) }}
{{- $origins = append $origins (tpl (toString .) $root | trim) }}
{{- end }}
{{- if and $origins (not (has "*" $origins)) $root.Values.ingress.enabled $root.Values.ingress.host.name }}
{{- $host := tpl (toString $root.Values.ingress.host.name) $root }}
{{- $origins = concat $origins (list (printf "https://%s" $host) (printf "http://%s" $host)) }}
{{- end }}
{{- join "," ($origins | uniq) }}
{{- end }}

{{- define "geoserver.validate" -}}
{{- /*
Contextos: o entrypoint da imagem recusa o que o Tomcat serviria noutro caminho;
aqui a mesma regra, mais a raiz (o nginx do chart usa "/" para o index.html) e
um contexto dentro do outro (o cookie de sessão de um iria junto para o outro).
*/}}
{{- $contexts := dict "master" (include "geoserver.master.contextPath" .) }}
{{- if .Values.cluster.enabled }}{{- $_ := set $contexts "slave" (include "geoserver.slave.contextPath" .) }}{{- end }}
{{- range $component, $path := $contexts }}
{{- if or (not (regexMatch "^(/[A-Za-z0-9._~-]+)+$" $path)) (regexMatch "/\\.\\.?(/|$)" $path) (eq $path "/ROOT") }}
{{- fail (printf "%s.config.contextPath: caminho inválido %q; use /segmento[/segmento...], cada segmento só com letras, dígitos e . _ ~ - (sem barra no fim, sem . ou .., e não / nem /ROOT)" $component $path) }}
{{- end }}
{{- end }}
{{- if .Values.cluster.enabled }}
{{- if or (hasPrefix (printf "%s/" $contexts.slave) $contexts.master) (hasPrefix (printf "%s/" $contexts.master) $contexts.slave) }}
{{- fail (printf "master.config.contextPath (%s) e slave.config.contextPath (%s): um não pode ficar dentro do outro" $contexts.master $contexts.slave) }}
{{- end }}
{{- end }}
{{- /* Chaves que só valem por componente não entram no config da raiz */}}
{{- range $k := list "contextPath" "proxyBaseURL" }}
{{- if hasKey ($.Values.config | default dict) $k }}
{{- fail (printf "config.%s: vale só por componente; use master.config.%s ou slave.config.%s" $k $k $k) }}
{{- end }}
{{- end }}
{{- range $k := list "rest" "cluster" }}
{{- if hasKey ($.Values.config | default dict) $k }}
{{- fail (printf "config.%s: vale só nos slaves; use slave.config.%s" $k $k) }}
{{- end }}
{{- end }}
{{- range $component := list "master" "slave" }}
{{- $c := include "geoserver.config" (dict "context" $ "component" $component) | fromYaml }}
{{- if dig "appSchema" "propertiesFile" "" $c }}
{{- fail (printf "%s.config.appSchema.propertiesFile: saiu; use config.appSchema.existingSecret, um Secret com a chave app-schema.properties que o chart monta (ver o README)" $component) }}
{{- end }}
{{- end }}
{{- range $component := list "master" "slave" }}
{{- $origins := include "geoserver.cors.origins" (dict "context" $ "component" $component) }}
{{- if $origins }}
{{- $list := splitList "," $origins }}
{{- if and (has "*" $list) (gt (len $list) 1) }}
{{- fail (printf "%s.config.cors.allowedOrigins: \"*\" não se combina com outras origens (%s)" $component $origins) }}
{{- end }}
{{- range $list }}
{{- if not (or (eq . "*") (regexMatch "^https?://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?$" .)) }}
{{- fail (printf "%s.config.cors.allowedOrigins: origem inválida %q; use \"*\" ou http(s)://host[:porta], sem caminho nem barra no fim (o navegador manda a origem assim)" $component .) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- if hasKey .Values "pvc" }}
{{- fail "pvc: a 2.0.0 usa persistence.data e persistence.cache (storage.className -> storageClass, storage.size -> size, storage.accessModes -> accessModes; os PVCs <fullname>-data e <fullname>-cache são mantidos). Ver o README" }}
{{- end }}
{{- if dig "autoscaling" "enabled" false .Values.master }}
{{- fail "master.autoscaling: o master tem uma réplica só (grava o diretório de dados); escale os slaves (cluster.enabled e slave.autoscaling)" }}
{{- end }}
{{- if gt (int .Values.master.replicaCount) 1 }}
{{- fail "master.replicaCount: o master tem no máximo uma réplica (grava o diretório de dados); escale os slaves com cluster.enabled" }}
{{- end }}
{{- if hasKey (.Values.nginx | default dict) "overrides" }}
{{- fail "nginx.overrides: saiu no nginx 1.x; o chart cria o ConfigMap do nginx e o monta por nginx.extraVolumes (ver o README)" }}
{{- end }}
{{- end }}
