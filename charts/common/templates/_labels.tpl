{{/*
Labels padrão (https://helm.sh/docs/chart_best_practices/labels/).
Uso: {{- include "common.labels.standard" . | nindent 4 }}
*/}}
{{- define "common.labels.standard" -}}
{{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end -}}
helm.sh/chart: {{ include "common.names.chart" $root }}
{{ include "common.labels.matchLabels" . }}
{{- if $root.Chart.AppVersion }}
app.kubernetes.io/version: {{ $root.Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ $root.Release.Service }}
{{- end }}

{{/*
Labels de seleção (selector de Deployment/StatefulSet/Service).
ATENÇÃO: o selector de Deployment e StatefulSet é imutável. Mudar a saída deste
helper quebra o "helm upgrade" de releases existentes.
*/}}
{{- define "common.labels.matchLabels" -}}
{{- $root := . }}{{- $component := "" }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $component = get . "component" | default "" }}{{- end -}}
app.kubernetes.io/name: {{ include "common.names.name" $root }}
app.kubernetes.io/instance: {{ $root.Release.Name }}
{{- if $component }}
app.kubernetes.io/component: {{ $component }}
{{- end }}
{{- end }}
