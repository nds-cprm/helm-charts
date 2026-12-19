{{/*
=============================================================================
 Segredos: existingSecret ou Secret gerado pelo chart
=============================================================================
Contrato de values sugerido para um bloco com segredos (ex.: "auth"):

  auth:
    existingSecret: ""        # Secret já existente (aceita tpl); o chart não cria nenhum
    existingSecretKeys: {}    # chave lógica -> chave no Secret existente, se forem diferentes
    password: ""              # usado quando o chart cria o Secret

Recomendação: em GitOps (Argo CD) ou "helm template", use existingSecret ou
informe os valores. A geração automática depende de "lookup", que fora do
cluster retorna vazio: sem a senha já existente, uma nova seria gerada a cada
renderização. Por isso a geração só acontece com generate: true.
*/}}

{{/*
Nome do Secret: existingSecret (com tpl) ou <fullname>[-component][-nameSuffix].
Parâmetros (dict): context, component, existingSecret, nameSuffix.
*/}}
{{- define "common.secrets.name" -}}
{{- $existing := get . "existingSecret" | default "" }}
{{- if $existing }}
{{- tpl $existing .context }}
{{- else }}
{{- $name := include "common.names.fullname" . }}
{{- with (get . "nameSuffix") }}
{{- $name = printf "%s-%s" $name . | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- $name }}
{{- end }}
{{- end }}

{{/*
Nome da chave dentro do Secret. Com existingSecret e um mapeamento em
existingSecretKeys, usa a chave mapeada; senão, a própria chave.
Parâmetros (dict): key, existingSecret, existingSecretKeys.
*/}}
{{- define "common.secrets.key" -}}
{{- $keys := get . "existingSecretKeys" | default dict }}
{{- if and (get . "existingSecret") (hasKey $keys .key) }}
{{- index $keys .key }}
{{- else }}
{{- .key }}
{{- end }}
{{- end }}

{{/*
Valor (texto puro) de uma chave de um Secret criado pelo chart, nesta ordem:
  1. "value" informado;
  2. o valor já existente no cluster (lookup do Secret secretName), para não
     trocar a senha a cada upgrade;
  3. gerado com randAlphaNum, se generate: true (um sorteio por Secret, chave
     e tamanho em cada render, guardado no contexto raiz: o Secret e o
     common.annotations.checksum, que o renderiza de novo, recebem o mesmo valor);
  4. erro, pedindo o valor ou um existingSecret.
Parâmetros (dict): context, secretName, key, value, generate (bool),
length (padrão 24), description (texto do erro; padrão: a chave).
*/}}
{{- define "common.secrets.value" -}}
{{- $root := .context }}
{{- $value := get . "value" | default "" | toString }}
{{- if $value }}
{{- $value }}
{{- else }}
{{- $current := lookup "v1" "Secret" $root.Release.Namespace .secretName }}
{{- $data := ($current | default dict).data | default dict }}
{{- if hasKey $data .key }}
{{- index $data .key | b64dec }}
{{- else if get . "generate" }}
{{- /* Um sorteio por chave em cada render: o common.annotations.checksum
       renderiza o Secret de novo, e um segundo randAlphaNum daria outro valor
       (o checksum da instalação não bateria com o do upgrade, e o pod
       reiniciaria no primeiro upgrade). O contexto raiz é o mesmo em todos
       os templates do chart. */}}
{{- $cache := get $root "commonGeneratedSecrets" }}
{{- if not (kindIs "map" $cache) }}
{{- $cache = dict }}
{{- $_ := set $root "commonGeneratedSecrets" $cache }}
{{- end }}
{{- $length := get . "length" | default 24 | int }}
{{- $cacheKey := printf "%s/%s/%d" .secretName .key $length }}
{{- if not (hasKey $cache $cacheKey) }}
{{- $_ := set $cache $cacheKey (randAlphaNum $length) }}
{{- end }}
{{- get $cache $cacheKey }}
{{- else }}
{{- fail (printf "%s: informe o valor ou um existingSecret" (get . "description" | default .key)) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Secret do chart. Não gera nada quando existingSecret está definido.
Parâmetros (dict):
  context, component, nameSuffix, existingSecret
  keep     true para anotar helm.sh/resource-policy: keep (o Secret sobrevive
           ao "helm uninstall"; útil para senhas geradas de bancos de dados)
  entries  lista de {key, value, generate, length, description}

  {{- include "common.secret" (dict "context" $ "nameSuffix" "auth"
        "existingSecret" .Values.auth.existingSecret
        "entries" (list
          (dict "key" "password" "value" .Values.auth.password "generate" true)
          (dict "key" "api-token" "value" .Values.auth.apiToken "description" "auth.apiToken"))) }}
*/}}
{{- define "common.secret" -}}
{{- if not (get . "existingSecret") }}
{{- $root := .context }}
{{- $name := include "common.secrets.name" . }}
{{- $data := dict }}
{{- range $entry := .entries }}
{{- $value := include "common.secrets.value" (merge (dict "context" $root "secretName" $name) $entry) }}
{{- $_ := set $data $entry.key ($value | b64enc) }}
{{- end -}}
apiVersion: v1
kind: Secret
metadata:
  name: {{ $name }}
  labels:
    {{- include "common.labels.standard" . | nindent 4 }}
  {{- if get . "keep" }}
  annotations:
    helm.sh/resource-policy: keep
  {{- end }}
type: Opaque
data:
  {{- toYaml $data | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Item de env que lê uma chave de um Secret.
Parâmetros (dict): name (variável), secretName, key, optional (bool).

  env:
    {{- include "common.secrets.envVar" (dict "name" "DB_PASSWORD" "secretName" $secret "key" $key) | nindent 4 }}
*/}}
{{- define "common.secrets.envVar" -}}
- name: {{ .name }}
  valueFrom:
    secretKeyRef:
      name: {{ .secretName }}
      key: {{ .key }}
      {{- if get . "optional" }}
      optional: true
      {{- end }}
{{- end }}
