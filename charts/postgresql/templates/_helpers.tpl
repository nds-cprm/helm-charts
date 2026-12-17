{{/*
Os helpers do chart delegam para a biblioteca "common".
Mantidos como API pública, para charts que usem o postgresql como subchart.
*/}}

{{- define "postgresql.name" -}}
{{- include "common.names.name" . }}
{{- end }}

{{- define "postgresql.fullname" -}}
{{- include "common.names.fullname" . }}
{{- end }}

{{- define "postgresql.chart" -}}
{{- include "common.names.chart" . }}
{{- end }}

{{- define "postgresql.labels" -}}
{{- include "common.labels.standard" . }}
{{- end }}

{{- define "postgresql.selectorLabels" -}}
{{- include "common.labels.matchLabels" . }}
{{- end }}

{{- define "postgresql.serviceAccountName" -}}
{{- include "common.names.serviceAccountName" . }}
{{- end }}

{{/*
Nome do Secret com a senha (auth.existingSecret ou <fullname>).
*/}}
{{- define "postgresql.secretName" -}}
{{- include "common.secrets.name" (dict "context" . "existingSecret" .Values.auth.existingSecret) }}
{{- end }}

{{/*
ConfigMap montado em /docker-entrypoint-initdb.d (vazio: nenhum).
*/}}
{{- define "postgresql.initdbConfigMap" -}}
{{- if .Values.initdb.scriptsConfigMap }}
{{- tpl .Values.initdb.scriptsConfigMap . }}
{{- else if .Values.initdb.scripts }}
{{- include "common.names.fullname" . }}-initdb
{{- end }}
{{- end }}

{{/*
Probes padrão: pg_isready por TCP em 127.0.0.1. Durante a inicialização, o
servidor temporário do entrypoint só escuta no socket Unix, então o pod não
fica pronto antes de os scripts de initdb terminarem. -U evita que o
pg_isready procure o usuário do processo no /etc/passwd (UID arbitrário).
A porta vem de PGPORT (containerPort).
*/}}
{{- define "postgresql.probes.defaults" -}}
{{- $cmd := list "pg_isready" "-h" "127.0.0.1" "-U" .Values.auth.username -}}
startupProbe:
  exec:
    command: {{ toJson $cmd }}
  periodSeconds: 5
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 60
livenessProbe:
  exec:
    command: {{ toJson $cmd }}
  periodSeconds: 10
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 6
readinessProbe:
  exec:
    command: {{ toJson $cmd }}
  periodSeconds: 10
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 3
{{- end }}

{{/*
Diretórios em que a imagem grava, além dos dados, com o filesystem somente
leitura (common.pod.writableVolumes). Um volume do usuário montado no mesmo
caminho (extraVolumeMounts) substitui o emptyDir.
  /var/run/postgresql  socket Unix e o lock dele
  /tmp                 passwd/group do nss_wrapper (UID que não existe na imagem)
*/}}
{{- define "postgresql.writableDirs" -}}
- name: run
  mountPath: /var/run/postgresql
- name: tmp
  mountPath: /tmp
{{- end }}
