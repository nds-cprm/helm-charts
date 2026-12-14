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
Lê <values>.image, ou o parâmetro "image" do dict. Falha com mensagem clara se
image.repository não for informado.
  {{ include "common.images.image" . }}
  {{ include "common.images.image" (dict "context" $ "image" .Values.sidecar.image) }}
*/}}
{{- define "common.images.image" -}}
{{- $root := . }}{{- $image := dict }}{{- $component := "" }}
{{- if hasKey . "context" }}
{{- $root = .context }}
{{- $values := get . "values" | default $root.Values }}
{{- $image = get . "image" | default $values.image }}
{{- $component = get . "component" | default "" }}
{{- else }}
{{- $image = .Values.image }}
{{- end }}
{{- if not (and (kindIs "map" $image) $image.repository) }}
{{- fail (printf "imagem%s: informe image.repository (formato: image.registry opcional, image.repository, image.tag ou image.digest)" (ternary (printf " do componente %q" $component) "" (ne $component ""))) }}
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

{{/*
Anotações de checksum para o template do Pod: quando o conteúdo de um
ConfigMap ou Secret gerado pelo próprio chart muda, o hash muda e o
Deployment/StatefulSet faz rollout. Substitui o padrão "rollme" (randAlphaNum),
que reiniciava os pods a cada upgrade, mesmo sem mudança.

Parâmetros (dict):
  context  contexto raiz ($)
  files    caminhos relativos a templates/ (ex.: "configmap.yaml", "master/configmap.yaml")

Gera uma linha por arquivo: checksum/<caminho sem .yaml, "/" trocado por "-">.

  template:
    metadata:
      annotations:
        {{- include "common.annotations.checksum" (dict "context" $ "files" (list "configmap.yaml" "secret.yaml")) | nindent 8 }}

Limitação: só cobre templates do próprio chart. ConfigMaps criados fora do
chart (ou pelo chart pai, no caso de subcharts) não entram no cálculo.
*/}}
{{- define "common.annotations.checksum" -}}
{{- $root := .context }}
{{- $lines := list }}
{{- range $file := .files }}
{{- $path := trimPrefix "/" $file }}
{{- $hash := include (print $root.Template.BasePath "/" $path) $root | sha256sum }}
{{- $lines = append $lines (printf "checksum/%s: %s" ($path | trimSuffix ".yaml" | replace "/" "-") $hash) }}
{{- end }}
{{- join "\n" $lines }}
{{- end }}
