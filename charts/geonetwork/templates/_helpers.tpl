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
- startup e liveness: arquivo estático da webapp. Responde quando o Tomcat e o
  contexto /geonetwork subiram, sem consultar o banco e sem criar sessão HTTP
  (catalog.search e info?type=site criam uma JSESSIONID a cada chamada). A
  startup dá até 10 min para o primeiro início (criação do banco).
- readiness: script healthcheck da imagem. Só passa quando o GeoNetwork (Jeeves)
  iniciou e o banco responde; confere o corpo de srv/eng/info?type=site, que
  devolve 200 com página de erro quando a aplicação falhou.
*/}}
{{- define "geonetwork.probes.defaults" -}}
startupProbe:
  httpGet:
    path: /geonetwork/images/logos/favicon.png
    port: http
  periodSeconds: 10
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 60
livenessProbe:
  httpGet:
    path: /geonetwork/images/logos/favicon.png
    port: http
  periodSeconds: 10
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 3
readinessProbe:
  exec:
    command:
      - healthcheck
  periodSeconds: 15
  timeoutSeconds: 10
  successThreshold: 1
  failureThreshold: 3
{{- end }}

{{/*
Estratégia do Deployment. Sem o value "strategy", usa Recreate quando há PVC
(o RollingUpdate travaria: um PVC ReadWriteOnce não monta em outro nó, e o
índice Lucene e o H2 ficam com lock do pod antigo). Sem PVC, omite o campo
(RollingUpdate do Kubernetes).
*/}}
{{- define "geonetwork.strategy" -}}
{{- $p := .Values.persistence }}
{{- if .Values.strategy }}
{{- toYaml .Values.strategy }}
{{- else if or $p.data.enabled $p.index.enabled }}
type: Recreate
{{- end }}
{{- end }}

{{/*
Diretórios em que a imagem grava, além dos dados e do índice, com o filesystem
somente leitura (common.pod.writableVolumes). Um volume do usuário montado no
mesmo caminho (extraVolumeMounts) substitui o emptyDir.
  /tmp                    passwd/group do nss_wrapper, hsperfdata da JVM e geonetwork.log
  /usr/local/tomcat/temp  caches do GeoNetwork (ehcache) e do GeoTools
  /usr/local/tomcat/work  JSPs compiladas pelo Tomcat
*/}}
{{- define "geonetwork.writableDirs" -}}
- name: tmp
  mountPath: /tmp
- name: tomcat-temp
  mountPath: /usr/local/tomcat/temp
- name: tomcat-work
  mountPath: /usr/local/tomcat/work
{{- end }}
