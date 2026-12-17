{{/*
Os helpers do chart delegam para a biblioteca "common".
Mantidos como API pública: o geoserver usa este chart como subchart (alias
activemq) e chama activemq.fullname via .Subcharts.activemq.
*/}}

{{- define "activemq.name" -}}
{{- include "common.names.name" . }}
{{- end }}

{{- define "activemq.fullname" -}}
{{- include "common.names.fullname" . }}
{{- end }}

{{- define "activemq.chart" -}}
{{- include "common.names.chart" . }}
{{- end }}

{{- define "activemq.labels" -}}
{{- include "common.labels.standard" . }}
{{- end }}

{{- define "activemq.selectorLabels" -}}
{{- include "common.labels.matchLabels" . }}
{{- end }}

{{- define "activemq.serviceAccountName" -}}
{{- include "common.names.serviceAccountName" . }}
{{- end }}

{{/*
Nome do Secret com as senhas (auth.existingSecret ou <fullname>).
*/}}
{{- define "activemq.secretName" -}}
{{- include "common.secrets.name" (dict "context" . "existingSecret" .Values.auth.existingSecret) }}
{{- end }}

{{/*
Chave de uma senha no Secret (web-password, connection-password, jmx-password),
com o mapeamento de auth.existingSecretKeys.
*/}}
{{- define "activemq.secretKey" -}}
{{- include "common.secrets.key" (dict "key" .key "existingSecret" .context.Values.auth.existingSecret "existingSecretKeys" .context.Values.auth.existingSecretKeys) }}
{{- end }}

{{/*
Diretórios em que a imagem grava, além dos dados, com o filesystem somente
leitura (common.pod.writableVolumes). Um volume do usuário montado no mesmo
caminho (extraVolumeMounts) substitui o emptyDir.
  /opt/apache-activemq/conf  cópia da configuração da imagem (init container
                             copy-conf); o entrypoint aplica as credenciais
                             com sed -i nesses arquivos
  /opt/apache-activemq/tmp   diretórios de trabalho do Jetty (console web)
  /tmp                       temporários da JVM
*/}}
{{- define "activemq.writableDirs" -}}
- name: conf
  mountPath: /opt/apache-activemq/conf
- name: activemq-tmp
  mountPath: /opt/apache-activemq/tmp
- name: tmp
  mountPath: /tmp
{{- end }}

{{/*
Probes padrão: conexão TCP na porta OpenWire. O console web pede senha (401),
e "bin/activemq status" abriria uma JVM a cada execução.
*/}}
{{- define "activemq.probes.defaults" -}}
startupProbe:
  tcpSocket:
    port: openwire
  periodSeconds: 5
  failureThreshold: 60
livenessProbe:
  tcpSocket:
    port: openwire
  periodSeconds: 10
  failureThreshold: 6
readinessProbe:
  tcpSocket:
    port: openwire
  periodSeconds: 10
  failureThreshold: 3
{{- end }}

{{/*
Recusa values da 0.1.x e combinações inválidas, com mensagem própria.
*/}}
{{- define "activemq.validate" -}}
{{- if hasKey .Values "config" }}
{{- fail "config.{connection,jmx,web} foi substituído por auth.{connection,jmx,web} na 1.0.0 (user -> username). Veja \"Atualização a partir da 0.1.x\" no README" }}
{{- end }}
{{- if (.Values.autoscaling | default dict).enabled }}
{{- fail "autoscaling foi removido na 1.0.0: o ActiveMQ roda um broker só (réplicas seriam brokers independentes atrás do mesmo Service)" }}
{{- end }}
{{- if gt (int .Values.replicaCount) 1 }}
{{- fail (printf "replicaCount: o chart roda um broker só (0 ou 1), recebido %v" .Values.replicaCount) }}
{{- end }}
{{- range $k := list "connection" "jmx" }}
{{- $a := index $.Values.auth $k }}
{{- if and $a.password (not $a.username) }}
{{- fail (printf "auth.%s.password informado sem auth.%s.username" $k $k) }}
{{- end }}
{{- end }}
{{- end }}
