{{/*
Os helpers do chart delegam para a biblioteca "common".
Mantidos como API pública: charts que usam o nginx como subchart (ex.: geoserver)
chamam "nginx.labels" com .Subcharts.nginx.
*/}}

{{- define "nginx.name" -}}
{{- include "common.names.name" . }}
{{- end }}

{{- define "nginx.fullname" -}}
{{- include "common.names.fullname" . }}
{{- end }}

{{- define "nginx.chart" -}}
{{- include "common.names.chart" . }}
{{- end }}

{{- define "nginx.labels" -}}
{{- include "common.labels.standard" . }}
{{- end }}

{{- define "nginx.selectorLabels" -}}
{{- include "common.labels.matchLabels" . }}
{{- end }}

{{- define "nginx.serviceAccountName" -}}
{{- include "common.names.serviceAccountName" . }}
{{- end }}

{{/*
Probes padrão do nginx (combinadas com os values por common.container.probes).
*/}}
{{- define "nginx.probes.defaults" -}}
livenessProbe:
  httpGet:
    path: /
    port: http
readinessProbe:
  httpGet:
    path: /
    port: http
{{- end }}

{{/*
Diretórios em que a imagem grava, com o filesystem somente leitura
(common.pod.writableVolumes). Os logs já são symlinks para stdout/stderr.
Um volume do usuário montado no mesmo caminho (extraVolumeMounts) substitui o
emptyDir.
*/}}
{{- define "nginx.writableDirs" -}}
- name: tmp
  mountPath: /tmp
{{- end }}
