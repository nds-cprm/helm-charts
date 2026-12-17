{{/*
=============================================================================
 securityContext não-root e compatibilidade com OpenShift/OKD
=============================================================================
Convenção do repositório: nenhum container roda como root, e as imagens precisam
funcionar com UID arbitrário (SCC restricted-v2 do OpenShift).

Os helpers combinam defaults seguros com o que o usuário informar nos values.
A combinação é por chave de primeiro nível: cada chave informada substitui a
do default inteira. Por exemplo, para adicionar uma capability é preciso
repetir o drop:
  securityContext:
    capabilities:
      drop: [ALL]
      add: [NET_BIND_SERVICE]

Adaptação ao OpenShift (values: global.openshift.adaptSecurityContext):
  auto      (padrão) adapta quando o cluster expõe a API security.openshift.io/v1
  force     sempre adapta
  disabled  nunca adapta
Adaptar significa remover runAsUser, runAsGroup, fsGroup e seLinuxOptions, que a
SCC atribui sozinha. Assim o mesmo values serve para minikube (onde fixar
fsGroup pode ser necessário) e para OpenShift/OKD.

Atenção: "helm template" sem cluster não conhece as APIs do OpenShift. Use
--api-versions security.openshift.io/v1 ou o modo "force". O Argo CD já informa
as APIs do cluster de destino.
*/}}

{{/*
"true" quando o cluster é OpenShift/OKD; vazio caso contrário.
Uso: {{- if include "common.compatibility.isOpenshift" . }}
*/}}
{{- define "common.compatibility.isOpenshift" -}}
{{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end -}}
{{- if $root.Capabilities.APIVersions.Has "security.openshift.io/v1" -}}
true
{{- end -}}
{{- end }}

{{/*
"true" quando o securityContext deve ser adaptado ao OpenShift; vazio caso contrário.
*/}}
{{- define "common.compatibility.adaptSecurityContext" -}}
{{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end -}}
{{- $global := $root.Values.global | default dict }}
{{- $mode := (($global.openshift | default dict).adaptSecurityContext | default "auto") | toString }}
{{- if not (has $mode (list "auto" "force" "disabled")) }}
{{- fail (printf "global.openshift.adaptSecurityContext deve ser auto, force ou disabled (recebido: %q)" $mode) }}
{{- end }}
{{- if or (eq $mode "force") (and (eq $mode "auto") (include "common.compatibility.isOpenshift" $root)) -}}
true
{{- end -}}
{{- end }}

{{/*
Uso interno: combina defaults e override e aplica a adaptação ao OpenShift.
Parâmetros: defaults (string YAML), override (map), root (contexto raiz).
*/}}
{{- define "common.securityContext.render" -}}
{{- $sc := fromYaml .defaults }}
{{- range $key, $value := (.override | default dict) }}
{{- $_ := set $sc $key $value }}
{{- end }}
{{- if include "common.compatibility.adaptSecurityContext" .root }}
{{- range $key := list "runAsUser" "runAsGroup" "fsGroup" "seLinuxOptions" }}
{{- $_ := unset $sc $key }}
{{- end }}
{{- end }}
{{- toYaml $sc }}
{{- end }}

{{/*
Defaults de securityContext (YAML). Usados pelos helpers abaixo e pelos
containers extras (common.pod.extraContainers / extraInitContainers).
*/}}
{{- define "common.securityContext.defaults.pod" -}}
runAsNonRoot: true
seccompProfile:
  type: RuntimeDefault
fsGroupChangePolicy: OnRootMismatch
{{- end }}

{{- define "common.securityContext.defaults.container" -}}
allowPrivilegeEscalation: false
capabilities:
  drop:
    - ALL
readOnlyRootFilesystem: true
{{- end }}

{{/*
securityContext do Pod. Values: <values>.podSecurityContext.
Defaults: runAsNonRoot: true, seccompProfile RuntimeDefault e
fsGroupChangePolicy: OnRootMismatch. Com fsGroup (que no OpenShift a SCC sempre
atribui), o kubelet ajusta dono e permissões de todos os arquivos do volume a
cada montagem; com OnRootMismatch, só quando a raiz do volume não tem o grupo
certo. Isso evita inícios lentos em volumes grandes. Use Always para voltar ao
comportamento padrão do Kubernetes.
Parâmetro opcional (dict): podSecurityContext, que substitui o value.

  spec:
    securityContext:
      {{- include "common.securityContext.pod" . | nindent 8 }}
*/}}
{{- define "common.securityContext.pod" -}}
{{- $root := . }}{{- $override := dict }}
{{- if hasKey . "context" }}
{{- $root = .context }}
{{- $values := get . "values" | default $root.Values }}
{{- $override = get . "podSecurityContext" | default $values.podSecurityContext }}
{{- else }}
{{- $override = .Values.podSecurityContext }}
{{- end -}}
{{- include "common.securityContext.render" (dict "defaults" (include "common.securityContext.defaults.pod" $root) "override" $override "root" $root) }}
{{- end }}

{{/*
securityContext do container. Values: <values>.securityContext.
Defaults: allowPrivilegeEscalation: false, capabilities.drop [ALL] e
readOnlyRootFilesystem: true. Com o filesystem da imagem somente leitura, o
chart monta um emptyDir em cada diretório em que a imagem grava (ver
common.pod.writableVolumes, em _storage.tpl).
Parâmetro opcional (dict): securityContext, que substitui o value (útil para
init containers e sidecars com necessidades próprias).

  containers:
    - name: app
      securityContext:
        {{- include "common.securityContext.container" . | nindent 12 }}
*/}}
{{- define "common.securityContext.container" -}}
{{- $root := . }}{{- $override := dict }}
{{- if hasKey . "context" }}
{{- $root = .context }}
{{- $values := get . "values" | default $root.Values }}
{{- $override = get . "securityContext" | default $values.securityContext }}
{{- else }}
{{- $override = .Values.securityContext }}
{{- end -}}
{{- include "common.securityContext.render" (dict "defaults" (include "common.securityContext.defaults.container" $root) "override" $override "root" $root) }}
{{- end }}
