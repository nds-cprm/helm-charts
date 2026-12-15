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
Junta <values>.imagePullSecrets (ou, se ausente, .Values.imagePullSecrets da
raiz) com global.imagePullSecrets, sem repetir nomes. Os nomes passam por "tpl".
global.imagePullSecrets vale também para os subcharts; use junto com
global.imageRegistry quando o mirror exigir credencial.
*/}}
{{- define "common.pod.imagePullSecrets" -}}
{{- $root := . }}{{- $values := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- $secrets := $values.imagePullSecrets | default $root.Values.imagePullSecrets | default list }}
{{- $global := ($root.Values.global | default dict).imagePullSecrets | default list }}
{{- $names := list }}
{{- range (concat $secrets $global) }}
{{- $name := "" }}
{{- if kindIs "string" . }}
{{- $name = . }}
{{- else if kindIs "map" . }}
{{- $name = get . "name" | default "" | toString }}
{{- end }}
{{- with $name }}
{{- $names = append $names (tpl . $root) }}
{{- end }}
{{- end }}
{{- with ($names | uniq) -}}
imagePullSecrets:
{{- range . }}
  - name: {{ . }}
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

{{/*
automountServiceAccountToken do Pod. Values: <values>.automountServiceAccountToken
(com contexto em dict, cai para o da raiz se o componente não definir).
Padrão: false. O token da ServiceAccount só é montado quando o chart (ou o
usuário) pede true, por exemplo para aplicações que chamam a API do Kubernetes.
O campo do Pod tem precedência sobre serviceAccount.automount (que vale para a
própria ServiceAccount).
Parâmetro opcional (dict): automount (bool), que substitui o value.

  spec:
    {{ include "common.pod.automountServiceAccountToken" . }}
*/}}
{{- define "common.pod.automountServiceAccountToken" -}}
{{- $root := . }}{{- $values := dict }}{{- $automount := false }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end }}
{{- if and (hasKey . "context") (hasKey . "automount") }}
{{- $automount = get . "automount" }}
{{- else if hasKey $values "automountServiceAccountToken" }}
{{- $automount = get $values "automountServiceAccountToken" }}
{{- else if hasKey $root.Values "automountServiceAccountToken" }}
{{- $automount = get $root.Values "automountServiceAccountToken" }}
{{- end -}}
automountServiceAccountToken: {{ ternary "true" "false" (eq (toString $automount) "true") }}
{{- end }}
