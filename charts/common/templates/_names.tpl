{{/*
=============================================================================
 Convenção de chamada dos helpers da biblioteca "common"
=============================================================================
Todos os helpers aceitam um destes dois argumentos:

  1. O contexto raiz do chart, em charts de um só componente:
       {{ include "common.names.fullname" . }}

  2. Um dict, em charts com vários componentes:
       {{ include "common.names.fullname" (dict "context" $ "component" "master" "values" .Values.master) }}

     - context   (obrigatório) contexto raiz ($)
     - component (opcional)    nome do componente: sufixo dos nomes e label
                               app.kubernetes.io/component
     - values    (opcional)    bloco de values do componente; o padrão é .Values

Os helpers de recursos completos (service, hpa, ingress...) aceitam parâmetros
extras no mesmo dict, documentados em cada um.

Regra de evolução: a biblioteca só muda de forma aditiva. Charts pai e
subcharts compartilham o mesmo espaço de nomes de "define"; mudar o
comportamento de um helper existente afeta quem usa outra versão. Para mudar
semântica, crie um helper novo.
*/}}

{{/*
Nota de implementação: "include" só retorna string, então não há como ter um
helper que devolva o contexto raiz. Cada helper repete a mesma linha:
  {{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end }}
*/}}

{{/*
Nome do chart (ou nameOverride).
*/}}
{{- define "common.names.name" -}}
{{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end -}}
{{- default $root.Chart.Name $root.Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Nome completo do release, limitado a 63 caracteres (DNS).
Se o nome do release já contém o nome do chart, usa só o release.
Com "component", acrescenta "-<component>".
*/}}
{{- define "common.names.fullname" -}}
{{- $root := . }}{{- $component := "" }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $component = get . "component" | default "" }}{{- end -}}
{{- $fullname := "" }}
{{- if $root.Values.fullnameOverride }}
{{- $fullname = $root.Values.fullnameOverride }}
{{- else }}
{{- $name := default $root.Chart.Name $root.Values.nameOverride }}
{{- if contains $name $root.Release.Name }}
{{- $fullname = $root.Release.Name }}
{{- else }}
{{- $fullname = printf "%s-%s" $root.Release.Name $name }}
{{- end }}
{{- end }}
{{- $fullname = $fullname | trunc 63 | trimSuffix "-" }}
{{- if $component }}
{{- printf "%s-%s" $fullname $component | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $fullname }}
{{- end }}
{{- end }}

{{/*
Nome e versão do chart, para o label helm.sh/chart.
*/}}
{{- define "common.names.chart" -}}
{{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end -}}
{{- printf "%s-%s" $root.Chart.Name $root.Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Nome da ServiceAccount (values: serviceAccount.create / serviceAccount.name).
A ServiceAccount é única por release, por isso usa sempre os values da raiz.
serviceAccount.name aceita tpl restrito (desde a 2.1.0), para um subchart usar
a ServiceAccount do chart pai: name: '{{ .Release.Name }}-app'. Só
referências a campos (ver common.tplvalues.restricted). Sem "{{", a saída é a
mesma de antes.
*/}}
{{- define "common.names.serviceAccountName" -}}
{{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end -}}
{{- $sa := $root.Values.serviceAccount | default dict }}
{{- $name := include "common.tplvalues.restricted" (dict "value" $sa.name "context" $root "path" "serviceAccount.name") }}
{{- if $sa.create }}
{{- default (include "common.names.fullname" $root) $name }}
{{- else }}
{{- default "default" $name }}
{{- end }}
{{- end }}
