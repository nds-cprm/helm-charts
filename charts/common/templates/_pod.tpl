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

{{/*
Probes do container: livenessProbe, readinessProbe e startupProbe.
Values: <values>.livenessProbe, <values>.readinessProbe e <values>.startupProbe.
Parâmetro opcional (dict): defaults, com as probes padrão do chart nas mesmas
chaves (dict ou string YAML):

  {{- $probes := `
  livenessProbe:
    httpGet: {path: /, port: http}
  readinessProbe:
    httpGet: {path: /, port: http}
  ` }}
  containers:
    - name: app
      {{- with (include "common.container.probes" (dict "context" $ "defaults" $probes)) }}
      {{- . | nindent 6 }}
      {{- end }}

Combinação de cada probe (default do chart + value):
  - os campos do value (initialDelaySeconds, periodSeconds, failureThreshold...)
    substituem os do default, chave a chave;
  - o handler do value (httpGet, tcpSocket, exec ou grpc), se for do mesmo
    tipo do default, é combinado com ele chave a chave (readinessProbe.httpGet.path
    sozinho mantém a porta); se for de outro tipo, substitui o do default
    inteiro, porque a API aceita um só (o merge do Helm somaria os dois);
  - enabled: false omite a probe;
  - probe sem handler (sem default e sem handler no value) é omitida; se o
    value pedir enabled: true sem handler, o render falha.
Os valores passam por "tpl". Retorna as chaves completas ("livenessProbe:"...),
ou nada.
*/}}
{{- define "common.container.probes" -}}
{{- $root := . }}{{- $values := dict }}{{- $defaults := dict }}{{- $component := "" }}
{{- if hasKey . "context" }}
{{- $root = .context }}
{{- $values = get . "values" | default $root.Values }}
{{- $defaults = get . "defaults" | default dict }}
{{- $component = get . "component" | default "" | toString }}
{{- else }}
{{- $values = .Values }}
{{- end }}
{{- if typeIs "string" $defaults }}{{- $defaults = fromYaml $defaults }}{{- end }}
{{- $prefix := ternary (printf "%s." $component) "" (ne $component "") }}
{{- $handlers := list "httpGet" "tcpSocket" "exec" "grpc" }}
{{- $out := list }}
{{- range $name := list "livenessProbe" "readinessProbe" "startupProbe" }}
{{- $value := get $values $name | default dict }}
{{- $probe := deepCopy (get $defaults $name | default dict) }}
{{- range $h := $handlers }}
{{- if and (hasKey $value $h) (not (hasKey $probe $h)) }}
{{- range $d := $handlers }}{{- $_ := unset $probe $d }}{{- end }}
{{- end }}
{{- end }}
{{- range $k, $v := $value }}
{{- if and (has $k $handlers) (kindIs "map" $v) (kindIs "map" (get $probe $k)) }}
{{- $merged := get $probe $k }}
{{- range $hk, $hv := $v }}{{- $_ := set $merged $hk $hv }}{{- end }}
{{- else }}
{{- $_ := set $probe $k $v }}
{{- end }}
{{- end }}
{{- $enabled := true }}
{{- if hasKey $probe "enabled" }}{{- $enabled = eq (toString $probe.enabled) "true" }}{{- end }}
{{- $_ := unset $probe "enabled" }}
{{- $found := list }}
{{- range $h := $handlers }}{{- if hasKey $probe $h }}{{- $found = append $found $h }}{{- end }}{{- end }}
{{- if $enabled }}
{{- if gt (len $found) 1 }}
{{- fail (printf "%s%s: informe um só handler (recebido: %s)" $prefix $name (join ", " $found)) }}
{{- else if $found }}
{{- $out = append $out (printf "%s:\n%s" $name (include "common.tplvalues.render" (dict "value" $probe "context" $root) | indent 2)) }}
{{- else if and (hasKey $value "enabled") (eq (toString $value.enabled) "true") }}
{{- fail (printf "%s%s.enabled é true, mas a probe não tem handler (httpGet, tcpSocket, exec ou grpc)" $prefix $name) }}
{{- end }}
{{- end }}
{{- end }}
{{- join "\n" $out }}
{{- end }}
