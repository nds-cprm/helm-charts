{{/*
Fragmentos do spec do Pod. Saída sem indentação e vazia quando não há nada a
renderizar; use com "with" para não deixar linhas em branco:

  spec:
    {{- with (include "common.pod.imagePullSecrets" .) }}
    {{- . | nindent 6 }}
    {{- end }}
*/}}

{{/*
imagePullSecrets: aceita lista de nomes ou de objetos {name: ...}.
Usa <values>.imagePullSecrets ou, se ausente, .Values.imagePullSecrets da raiz.
*/}}
{{- define "common.pod.imagePullSecrets" -}}
{{- $root := . }}{{- $values := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- $secrets := $values.imagePullSecrets | default $root.Values.imagePullSecrets }}
{{- if $secrets -}}
imagePullSecrets:
{{- range $secrets }}
  {{- if kindIs "string" . }}
  - name: {{ . }}
  {{- else }}
  - {{ toYaml . | indent 4 | trim }}
  {{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Agendamento: nodeSelector, affinity, tolerations, topologySpreadConstraints e
priorityClassName de <values>. Os valores passam por "tpl".
*/}}
{{- define "common.pod.scheduling" -}}
{{- include "common.pod.scheduling.render" . | trim }}
{{- end }}

{{- define "common.pod.scheduling.render" -}}
{{- $root := . }}{{- $values := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- with $values.nodeSelector }}
nodeSelector:
  {{- include "common.tplvalues.render" (dict "value" . "context" $root) | nindent 2 }}
{{- end }}
{{- with $values.affinity }}
affinity:
  {{- include "common.tplvalues.render" (dict "value" . "context" $root) | nindent 2 }}
{{- end }}
{{- with $values.tolerations }}
tolerations:
  {{- include "common.tplvalues.render" (dict "value" . "context" $root) | nindent 2 }}
{{- end }}
{{- with $values.topologySpreadConstraints }}
topologySpreadConstraints:
  {{- include "common.tplvalues.render" (dict "value" . "context" $root) | nindent 2 }}
{{- end }}
{{- with $values.priorityClassName }}
priorityClassName: {{ . | quote }}
{{- end }}
{{- end }}
