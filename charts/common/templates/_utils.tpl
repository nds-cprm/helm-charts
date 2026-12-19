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
Renderiza uma string com "tpl" restrito: cada {{ }} só pode ser uma
referência a campo de .Release, .Chart, .Values ou .Capabilities, como
{{ .Release.Name }} ou {{- .Values.app.name -}}. Funções e pipes (lookup,
include, tpl, printf, "|"...) são recusados: um value não consegue ler objetos
do cluster (lookup), nem diretamente nem por um helper que o use (include de
common.secrets.value). O valor do campo entra como texto e não é processado de
novo. Sem "{{", devolve o valor sem mudança.
Parâmetros (dict): value, context (contexto raiz), path (nome do value, para a
mensagem de erro).
  {{ include "common.tplvalues.restricted" (dict "value" $sa.name "context" $root "path" "serviceAccount.name") }}
*/}}
{{- define "common.tplvalues.restricted" -}}
{{- $value := toString (.value | default "") }}
{{- if contains "{{" $value }}
{{- $field := `\{\{-?\s*\.(Release|Chart|Values|Capabilities)(\.[A-Za-z0-9_]+)+\s*-?\}\}` }}
{{- $rest := regexReplaceAll $field $value "" }}
{{- if or (contains "{{" $rest) (contains "}}" $rest) }}
{{- fail (printf "%s: só aceita referências a campos, como {{ .Release.Name }} ou {{ .Values.x }}; funções e pipes (lookup, include, printf, |...) não são permitidos (recebido: %q)" .path $value) }}
{{- end }}
{{- tpl $value .context }}
{{- else }}
{{- $value }}
{{- end }}
{{- end }}

{{/*
Imagem do container: [registry/]repository(:tag|@digest).
A tag padrão é o appVersion do chart. global.imageRegistry, se definido,
substitui o registry (ver common.images.globalRegistry).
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
{{- $ref := "" }}
{{- if $image.digest }}
{{- $ref = printf "%s@%s" $repository $image.digest }}
{{- else }}
{{- $ref = printf "%s:%s" $repository (toString ($image.tag | default $root.Chart.AppVersion)) }}
{{- end }}
{{- include "common.images.globalRegistry" (dict "context" $root "image" $ref) }}
{{- end }}

{{/*
Aplica global.imageRegistry a uma referência de imagem completa (string).
Sem global.imageRegistry, devolve a referência sem mudança. Com ele, troca o
registry da referência (primeiro segmento com "." ou ":", ou "localhost") pelo
global; se a referência não tiver registry, só acrescenta o global na frente.
Usado por common.images.image e pelas imagens padrão da biblioteca (busybox do
helm test e do waitFor). Imagens de extraContainers/extraInitContainers não
passam por aqui.
  docker.io/nginx/nginx-unprivileged:1.30.9 -> <global>/nginx/nginx-unprivileged:1.30.9
  docker.io/library/busybox:1.38            -> <global>/library/busybox:1.38

  image: {{ include "common.images.globalRegistry" (dict "context" $ "image" "docker.io/library/busybox:1.38") }}
*/}}
{{- define "common.images.globalRegistry" -}}
{{- $root := .context }}
{{- $ref := .image | toString }}
{{- $registry := (($root.Values.global | default dict).imageRegistry | default "") | toString | trimSuffix "/" }}
{{- if $registry }}
{{- $parts := splitList "/" $ref }}
{{- $head := first $parts }}
{{- if and (gt (len $parts) 1) (or (contains "." $head) (contains ":" $head) (eq $head "localhost")) }}
{{- $parts = rest $parts }}
{{- end }}
{{- $ref = printf "%s/%s" $registry (join "/" $parts) }}
{{- end }}
{{- $ref }}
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

{{/*
Resources padrão dos containers auxiliares da biblioteca (busybox do helm test
e do waitFor). Pequenos, mas com requests e limits de CPU e memória, para que
o pod seja aceito em namespaces com ResourceQuota e sem LimitRange (comum em
projetos do OpenShift).
Parâmetro (dict): params, os parâmetros do helper. Se tiverem a chave
"resources", ela substitui o padrão; com {}, o bloco é omitido.
Retorna YAML (vazio quando não há resources).
*/}}
{{- define "common.resources.auxiliary" -}}
{{- $res := dict "requests" (dict "cpu" "10m" "memory" "16Mi") "limits" (dict "cpu" "100m" "memory" "32Mi") }}
{{- if and (kindIs "map" .params) (hasKey .params "resources") }}
{{- $res = get .params "resources" | default dict }}
{{- end }}
{{- with $res }}
{{- toYaml . }}
{{- end }}
{{- end }}
