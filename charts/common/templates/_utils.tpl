{{/*
Renderiza um valor (string ou estrutura) como YAML, processando templates
contidos nele com "tpl". Permite values como: nodeSelector: {zone: "{{ .Release.Namespace }}"}
Uso: {{ include "common.tplvalues.render" (dict "value" .Values.affinity "context" $) }}
*/}}
{{- define "common.tplvalues.render" -}}
{{- $value := typeIs "string" .value | ternary .value (.value | toYaml) }}
{{- if contains "{{" (toJson .value) }}
{{- tpl $value .context }}
{{- else }}
{{- $value }}
{{- end }}
{{- end }}

{{/*
Imagem do container: [registry/]repository(:tag|@digest).
A tag padrão é o appVersion do chart.
Lê <values>.image, ou o parâmetro "image" do dict:
  {{ include "common.images.image" . }}
  {{ include "common.images.image" (dict "context" $ "image" .Values.sidecar.image) }}
*/}}
{{- define "common.images.image" -}}
{{- $root := . }}{{- $values := .Values }}{{- $image := dict }}
{{- if hasKey . "context" }}
{{- $root = .context }}{{- $values = .values | default $root.Values }}
{{- $image = .image | default $values.image }}
{{- else }}
{{- $image = $values.image }}
{{- end }}
{{- $repository := $image.repository }}
{{- if $image.registry }}
{{- $repository = printf "%s/%s" $image.registry $repository }}
{{- end }}
{{- if $image.digest }}
{{- printf "%s@%s" $repository $image.digest }}
{{- else }}
{{- printf "%s:%s" $repository (toString ($image.tag | default $root.Chart.AppVersion)) }}
{{- end }}
{{- end }}
