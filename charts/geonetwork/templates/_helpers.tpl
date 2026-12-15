{{/*
Os helpers do chart delegam para a biblioteca "common".
Mantidos como API pública, para charts que usem o geonetwork como subchart.
*/}}

{{- define "geonetwork.name" -}}
{{- include "common.names.name" . }}
{{- end }}

{{- define "geonetwork.fullname" -}}
{{- include "common.names.fullname" . }}
{{- end }}

{{- define "geonetwork.chart" -}}
{{- include "common.names.chart" . }}
{{- end }}

{{- define "geonetwork.labels" -}}
{{- include "common.labels.standard" . }}
{{- end }}

{{- define "geonetwork.selectorLabels" -}}
{{- include "common.labels.matchLabels" . }}
{{- end }}

{{- define "geonetwork.serviceAccountName" -}}
{{- include "common.names.serviceAccountName" . }}
{{- end }}

{{/*
Probes padrão do geonetwork (combinadas com os values por common.container.probes).
*/}}
{{- define "geonetwork.probes.defaults" -}}
livenessProbe:
  httpGet:
    path: /geonetwork
    port: http
  initialDelaySeconds: 60
  timeoutSeconds: 5
  periodSeconds: 10
  successThreshold: 1
  failureThreshold: 3
{{- end }}
