{{/*
Labels padrão (https://helm.sh/docs/chart_best_practices/labels/).
Uso: {{- include "common.labels.standard" . | nindent 4 }}
*/}}
{{- define "common.labels.standard" -}}
{{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end -}}
helm.sh/chart: {{ include "common.names.chart" $root }}
{{ include "common.labels.matchLabels" . }}
{{- with (include "common.labels.version" $root) }}
app.kubernetes.io/version: {{ . | quote }}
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

{{/*
Valor do label app.kubernetes.io/version a partir do appVersion, ajustado às
regras de valor de label (até 63 caracteres; letras, números, "-", "_" e ".";
começa e termina com letra ou número). "+" (metadado de build do SemVer) e
outros caracteres inválidos viram "_", como em helm.sh/chart.
  1.0.0+build.7 -> 1.0.0_build.7
Vazio quando não há appVersion. A tag padrão da imagem continua usando o
appVersion original.
*/}}
{{- define "common.labels.version" -}}
{{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end -}}
{{- $v := $root.Chart.AppVersion | default "" | toString }}
{{- $v = regexReplaceAll "[^A-Za-z0-9._-]" $v "_" | trunc 63 }}
{{- $v = regexReplaceAll "^[^A-Za-z0-9]+" $v "" }}
{{- regexReplaceAll "[^A-Za-z0-9]+$" $v "" }}
{{- end }}

{{/*
Labels do template do Pod: os de seleção (common.labels.matchLabels), na mesma
ordem, app.kubernetes.io/version (se houver appVersion) e
app.kubernetes.io/managed-by, seguidos dos labels extras de <values>.podLabels.
Não inclui helm.sh/chart: ele muda a cada versão do chart e reiniciaria os pods
em todo upgrade, mesmo sem mudança neles. O version muda com o appVersion, o que
normalmente já acompanha a troca da imagem.
  - podLabels não sobrescreve esses labels: chaves iguais são descartadas
    (no caso do selector, senão o Deployment/StatefulSet não acharia os pods);
  - os valores passam por "tpl" e viram string (label só aceita string).
Parâmetro opcional (dict): podLabels, que substitui o value.

  template:
    metadata:
      labels:
        {{- include "common.labels.pod" . | nindent 8 }}
*/}}
{{- define "common.labels.pod" -}}
{{- $root := . }}{{- $values := dict }}{{- $extra := dict }}
{{- if hasKey . "context" }}
{{- $root = .context }}
{{- $values = get . "values" | default $root.Values }}
{{- $extra = get . "podLabels" | default $values.podLabels }}
{{- else }}
{{- $extra = .Values.podLabels }}
{{- end }}
{{- $match := include "common.labels.matchLabels" . }}
{{- with (include "common.labels.version" $root) }}
{{- $match = printf "%s\napp.kubernetes.io/version: %s" $match (quote .) }}
{{- end }}
{{- $match = printf "%s\napp.kubernetes.io/managed-by: %s" $match $root.Release.Service }}
{{- $labels := dict }}
{{- with $extra }}
{{- $selector := fromYaml $match }}
{{- range $k, $v := (fromYaml (include "common.tplvalues.render" (dict "value" . "context" $root))) }}
{{- if not (hasKey $selector $k) }}
{{- $_ := set $labels $k (toString $v) }}
{{- end }}
{{- end }}
{{- end }}
{{- $match }}
{{- with $labels }}
{{ toYaml . }}
{{- end }}
{{- end }}
