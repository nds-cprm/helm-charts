{{/*
Os helpers do chart delegam para a biblioteca "common".
Mantidos como API pública, para charts que usem o dspace como subchart.
*/}}

{{- define "dspace.name" -}}
{{- include "common.names.name" . }}
{{- end }}

{{- define "dspace.fullname" -}}
{{- include "common.names.fullname" . }}
{{- end }}

{{- define "dspace.chart" -}}
{{- include "common.names.chart" . }}
{{- end }}

{{- define "dspace.labels" -}}
{{- include "common.labels.standard" . }}
{{- end }}

{{- define "dspace.selectorLabels" -}}
{{- include "common.labels.matchLabels" . }}
{{- end }}

{{- define "dspace.serviceAccountName" -}}
{{- include "common.names.serviceAccountName" . }}
{{- end }}

{{/* Nomes de cada componente (<fullname>-<componente>), os mesmos da 0.x */}}
{{- define "dspace.backendFullname" -}}
{{- include "common.names.fullname" (dict "context" . "component" "backend") }}
{{- end }}

{{- define "dspace.frontendFullname" -}}
{{- include "common.names.fullname" (dict "context" . "component" "frontend") }}
{{- end }}

{{- define "dspace.solrFullname" -}}
{{- include "common.names.fullname" (dict "context" . "component" "solr") }}
{{- end }}

{{/*
Esquema das URLs públicas: https com config.https ou com um tlsSecretName.
*/}}
{{- define "dspace.https" -}}
{{- if or .Values.config.https .Values.config.server.tlsSecretName .Values.config.ui.tlsSecretName }}true{{ end }}
{{- end }}

{{/* Host público da API (config.server.host; vazio: o mesmo da interface) */}}
{{- define "dspace.serverHost" -}}
{{- tpl (.Values.config.server.host | default .Values.config.ui.host) . }}
{{- end }}

{{- define "dspace.uiHost" -}}
{{- tpl .Values.config.ui.host . }}
{{- end }}

{{/* Porta pública da API: config.server.port, ou 443/80 conforme o esquema */}}
{{- define "dspace.serverPort" -}}
{{- .Values.config.server.port | default (ternary 443 80 (eq (include "dspace.https" .) "true")) }}
{{- end }}

{{/* URL pública de um host e caminho, omitindo a porta padrão do esquema */}}
{{- define "dspace.publicUrl" -}}
{{- $https := eq (include "dspace.https" .context) "true" }}
{{- $port := toString (.port | default "") }}
{{- $default := ternary "443" "80" $https }}
{{- printf "%s://%s%s%s" (ternary "https" "http" $https) .host (ternary "" (printf ":%s" $port) (or (eq $port "") (eq $port $default))) (.path | trimSuffix "/") }}
{{- end }}

{{- define "dspace.serverUrl" -}}
{{- include "dspace.publicUrl" (dict "context" . "host" (include "dspace.serverHost" .) "port" (include "dspace.serverPort" .) "path" .Values.config.server.path) }}
{{- end }}

{{- define "dspace.uiUrl" -}}
{{- include "dspace.publicUrl" (dict "context" . "host" (include "dspace.uiHost" .) "path" .Values.config.ui.path) }}
{{- end }}

{{/* URL interna da API, usada pelo frontend para esperar o backend */}}
{{- define "dspace.backendInternalUrl" -}}
{{- printf "http://%s:%v%s/api" (include "dspace.backendFullname" .) .Values.backend.service.port (.Values.config.server.path | trimSuffix "/") }}
{{- end }}

{{/* URL do Solr: solr.url (externo) ou o Service do Solr do chart */}}
{{- define "dspace.solrUrl" -}}
{{- if .Values.solr.enabled }}
{{- printf "http://%s:%v/solr" (include "dspace.solrFullname" .) .Values.solr.service.port }}
{{- else }}
{{- required "solr.url: informe a URL do Solr externo (ex.: http://solr:8983/solr) ou use solr.enabled: true" (tpl (.Values.solr.url | default "") .) }}
{{- end }}
{{- end }}

{{/* Host do banco (aceita tpl) */}}
{{- define "dspace.databaseHost" -}}
{{- required "database.host: informe o host do PostgreSQL" (tpl (toString (.Values.database.host | default "")) .) }}
{{- end }}

{{/* Nome e chave do Secret com a senha do banco */}}
{{- define "dspace.databaseSecretName" -}}
{{- include "common.secrets.name" (dict "context" . "component" "backend" "nameSuffix" "db" "existingSecret" .Values.database.existingSecret) }}
{{- end }}

{{- define "dspace.databaseSecretKey" -}}
{{- include "common.secrets.key" (dict "key" "password" "existingSecret" .Values.database.existingSecret "existingSecretKeys" .Values.database.existingSecretKeys) }}
{{- end }}

{{/* Imagem com o sufixo padrão da tag (backend: -nonroot; frontend: -dist) */}}
{{- define "dspace.image" -}}
{{- $img := deepCopy .values.image }}
{{- if not (or $img.tag $img.digest) }}
{{- $_ := set $img "tag" (printf "%s%s" .context.Chart.AppVersion (.suffix | default "")) }}
{{- end }}
{{- include "common.images.image" (dict "context" .context "component" .component "image" $img) }}
{{- end }}

{{/*
Probes padrão do backend. startup e liveness: raiz da API (não consulta o
banco). readiness: core/sites, que responde 500 com o banco fora do ar (o
/actuator/health do DSpace responde 200 mesmo com status DOWN).
*/}}
{{- define "dspace.backend.probes" -}}
{{- $path := .Values.config.server.path | trimSuffix "/" -}}
startupProbe:
  httpGet:
    path: {{ $path }}/api
    port: http
  periodSeconds: 10
  timeoutSeconds: 5
  failureThreshold: 30
livenessProbe:
  httpGet:
    path: {{ $path }}/api
    port: http
  periodSeconds: 30
  timeoutSeconds: 10
  failureThreshold: 3
readinessProbe:
  httpGet:
    path: {{ $path }}/api/core/sites
    port: http
  periodSeconds: 15
  timeoutSeconds: 10
  failureThreshold: 3
{{- end }}

{{/*
Probes padrão do frontend: arquivo estático servido pelo Express. Páginas
renderizadas no servidor (/home) dependem do backend e podem travar.
*/}}
{{- define "dspace.frontend.probes" -}}
{{- $path := printf "%s/assets/images/favicon.ico" (.Values.config.ui.path | trimSuffix "/") -}}
startupProbe:
  httpGet:
    path: {{ $path }}
    port: http
  periodSeconds: 5
  timeoutSeconds: 5
  failureThreshold: 60
livenessProbe:
  httpGet:
    path: {{ $path }}
    port: http
  periodSeconds: 20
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

{{/* Probes padrão do Solr: info do sistema (vivo) e ping do core search (pronto) */}}
{{- define "dspace.solr.probes" -}}
startupProbe:
  httpGet:
    path: /solr/admin/info/system
    port: http
  periodSeconds: 5
  timeoutSeconds: 5
  failureThreshold: 60
livenessProbe:
  httpGet:
    path: /solr/admin/info/system
    port: http
  periodSeconds: 20
  timeoutSeconds: 10
  failureThreshold: 3
readinessProbe:
  httpGet:
    path: /solr/search/admin/ping
    port: http
  periodSeconds: 10
  timeoutSeconds: 10
  failureThreshold: 3
{{- end }}

{{/*
Recusa values da 0.x, que seriam ignorados em silêncio (o schema aceita
chaves desconhecidas e roda antes dos templates).
*/}}
{{- define "dspace.validate" -}}
{{- $readme := "Veja \"Atualização a partir da 0.x\" no README" }}
{{- if .Values.services }}
{{- fail (printf "services.* foi substituído na 1.0.0 por backend, frontend e solr (services.backend.pvc -> backend.persistence; o banco embutido saiu: use database.*). %s" $readme) }}
{{- end }}
{{- range $k := list "db" "solr" "jvm" "dir" }}
{{- if hasKey $.Values.config $k }}
{{- fail (printf "config.%s saiu na 1.0.0 (config.db -> database, config.solr -> solr.enabled/solr.url, config.jvm -> backend.jvmOptions, config.dir é fixo em /dspace). %s" $k $readme) }}
{{- end }}
{{- end }}
{{- range $k := list "scheduledTasks" "forceMigrate" }}
{{- if hasKey $.Values.config $k }}
{{- fail (printf "config.%s saiu na 1.0.0 (config.scheduledTasks -> scheduledTasks.tasks, com dspaceCommand, schedule e extraEnv; config.forceMigrate não tinha efeito: a migração roda a cada início no init container database-migrate). %s" $k $readme) }}
{{- end }}
{{- end }}
{{- if hasKey .Values.ingress "host" }}
{{- fail (printf "ingress.host saiu na 1.0.0: os hosts vêm de config.ui.host e config.server.host, e o Ingress só é criado com ingress.enabled: true. %s" $readme) }}
{{- end }}
{{- end }}

{{/*
Diretórios em que cada imagem grava, além dos volumes de dados, com o
filesystem somente leitura (common.pod.writableVolumes). Um volume do usuário
montado no mesmo caminho (extraVolumeMounts do componente) substitui o
emptyDir; por exemplo, um PVC em /dspace/sitemaps para manter os sitemaps.
*/}}
{{- define "dspace.backend.writableDirs" -}}
- {name: tmp, mountPath: /tmp}
- {name: log, mountPath: /dspace/log}
- {name: upload, mountPath: /dspace/upload}
- {name: oai, mountPath: /dspace/var/oai}
- {name: sitemaps, mountPath: /dspace/sitemaps}
- {name: exports, mountPath: /dspace/exports}
- {name: imports, mountPath: /dspace/imports}
- {name: reports, mountPath: /dspace/reports}
- {name: ctqueues, mountPath: /dspace/ctqueues}
- {name: ctscripts, mountPath: /dspace/ctscripts}
- {name: handle-server, mountPath: /dspace/handle-server}
{{- end }}

{{/*
Frontend: /tmp (PM2_HOME) e os assets, onde o SSR grava o config.json a cada
início (o init container copy-assets copia os arquivos da imagem).
*/}}
{{- define "dspace.frontend.writableDirs" -}}
- {name: tmp, mountPath: /tmp}
- {name: assets, mountPath: /app/dist/browser/assets}
{{- end }}

{{/*
Solr: /var/solr (solr.xml, logs e pid; os cores ficam no PVC em
/var/solr/data) e /tmp (temporários do Jetty).
*/}}
{{- define "dspace.solr.writableDirs" -}}
- {name: tmp, mountPath: /tmp}
- {name: var-solr, mountPath: /var/solr}
{{- end }}
