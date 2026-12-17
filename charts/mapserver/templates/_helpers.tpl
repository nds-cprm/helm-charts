{{/*
Os helpers do chart delegam para a biblioteca "common".
Mantidos como API pública, para charts que usem o mapserver como subchart.
*/}}

{{- define "mapserver.name" -}}
{{- include "common.names.name" . }}
{{- end }}

{{- define "mapserver.fullname" -}}
{{- include "common.names.fullname" . }}
{{- end }}

{{- define "mapserver.chart" -}}
{{- include "common.names.chart" . }}
{{- end }}

{{- define "mapserver.labels" -}}
{{- include "common.labels.standard" . }}
{{- end }}

{{- define "mapserver.selectorLabels" -}}
{{- include "common.labels.matchLabels" . }}
{{- end }}

{{- define "mapserver.serviceAccountName" -}}
{{- include "common.names.serviceAccountName" . }}
{{- end }}

{{/*
Diretório em que o chart monta o mapserver.conf gerado (ConfigMap) e a chave do
msencrypt (Secret). Fora de /var/lib/mapserver, que é o volume dos mapfiles.
*/}}
{{- define "mapserver.configDir" -}}
/etc/mapserver
{{- end }}

{{- define "mapserver.keyDir" -}}
/etc/mapserver-key
{{- end }}

{{/*
Arquivo de configuração lido pelo MapServer: config.file, se informado, ou o
gerado pelo chart.
*/}}
{{- define "mapserver.configFile" -}}
{{- .Values.config.file | default (printf "%s/mapserver.conf" (include "mapserver.configDir" .)) }}
{{- end }}

{{/* Secret da chave do msencrypt e a chave dentro dele */}}
{{- define "mapserver.msencrypt.secretName" -}}
{{- include "common.secrets.name" (dict "context" . "nameSuffix" "msencrypt" "existingSecret" .Values.msencrypt.existingSecret) }}
{{- end }}

{{- define "mapserver.msencrypt.secretKey" -}}
{{- if .Values.msencrypt.existingSecret }}
{{- .Values.msencrypt.existingSecretKey | default "mskey" }}
{{- else -}}
mskey
{{- end }}
{{- end }}

{{/*
Diretórios em que a imagem grava, com o filesystem somente leitura
(common.pod.writableVolumes). Um volume do usuário montado no mesmo caminho
(extraVolumeMounts) substitui o emptyDir.
  /tmp  passwd do nss_wrapper (UID fora do /etc/passwd, como o 1000 da imagem e
        o do OpenShift) e o FIFO do log de erros do start.sh
*/}}
{{- define "mapserver.writableDirs" -}}
- name: tmp
  mountPath: /tmp
{{- end }}

{{/*
Probes padrão: o script healthcheck da imagem faz um pedido FastCGI à porta
local (alias HEALTHCHECK do mapserver.conf, um PNG vazio de 1x1). Só passa
quando um worker mapserv responde, e não depende dos mapfiles nem grava no log.
Uma probe tcpSocket só veria a porta aberta pelo spawn-fcgi.
*/}}
{{- define "mapserver.probes.defaults" -}}
startupProbe:
  exec:
    command:
      - healthcheck
  periodSeconds: 5
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 12
livenessProbe:
  exec:
    command:
      - healthcheck
  periodSeconds: 30
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 3
readinessProbe:
  exec:
    command:
      - healthcheck
  periodSeconds: 10
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 3
{{- end }}

{{/*
Validação dos values. Chama-se no Deployment.
*/}}
{{- define "mapserver.validate" -}}
{{- if ne (toString .Values.service.type) "ClusterIP" }}
{{- fail (printf "service.type: o MapServer fala só FastCGI e não pode ser exposto para fora do cluster; use ClusterIP com um proxy reverso na frente (recebido %q)" (toString .Values.service.type)) }}
{{- end }}
{{- range $k, $v := .Values.config.maps }}
{{- if not (regexMatch "^[A-Za-z0-9_]+$" $k) }}
{{- fail (printf "config.maps: alias %q inválido (use letras, números e _)" $k) }}
{{- end }}
{{- if eq (upper $k) "HEALTHCHECK" }}
{{- fail "config.maps: o alias HEALTHCHECK é reservado (usado pelas probes)" }}
{{- end }}
{{- if or (not $v) (contains "\"" (toString $v)) }}
{{- fail (printf "config.maps.%s: informe o caminho do mapfile, sem aspas" $k) }}
{{- end }}
{{- end }}
{{- $fixed := list "MS_MAP_PATTERN" "MS_MAP_BAD_PATTERN" "MS_MAPFILE_PATTERN" "MS_MAPFILE" "MS_CONTEXT_PATTERN" "MS_CONTEXT_BAD_PATTERN" "MS_ENCRYPTION_KEY" }}
{{- range $k, $v := .Values.config.env }}
{{- if not (regexMatch "^[A-Za-z0-9_]+$" $k) }}
{{- fail (printf "config.env: nome %q inválido" $k) }}
{{- end }}
{{- if has $k $fixed }}
{{- fail (printf "config.env.%s: opção fixada pelo chart (use config.mapPattern para MS_MAP_PATTERN e msencrypt para MS_ENCRYPTION_KEY)" $k) }}
{{- end }}
{{- if contains "\"" (toString $v) }}
{{- fail (printf "config.env.%s: o valor não pode ter aspas" $k) }}
{{- end }}
{{- end }}
{{- with .Values.msencrypt }}
{{- if and .enabled (not .existingSecret) }}
{{- if not (regexMatch "^[0-9A-Fa-f]{32}$" (toString .key | trim)) }}
{{- fail "msencrypt.key: informe a chave gerada por \"msencrypt -keygen\" (32 caracteres hexadecimais) ou msencrypt.existingSecret" }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
