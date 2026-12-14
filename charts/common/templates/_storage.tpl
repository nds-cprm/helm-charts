{{/*
=============================================================================
 Armazenamento persistente (PersistentVolumeClaim)
=============================================================================
Contrato de values (bloco "persistence" do chart ou do componente):

  persistence:
    enabled: false
    existingClaim: ""        # PVC já existente (aceita tpl); o chart não cria nenhum
    storageClass: ""         # "" = classe padrão do cluster; "-" = storageClassName: ""
    accessModes: [ReadWriteOnce]
    size: 8Gi                # obrigatório quando o chart cria o PVC
    volumeMode: ""           # opcional (Filesystem ou Block)
    volumeName: ""           # opcional: liga a um PV específico (sem storageClass, usa "")
    selector: {}             # opcional: seleciona PVs por label
    annotations: {}          # aceita tpl
    labels: {}               # aceita tpl
    keep: false              # helm.sh/resource-policy: keep (sobrevive ao uninstall)
    emptyDir: {}             # com enabled: false, opções do emptyDir (ex.: sizeLimit)

Todos os helpers aceitam o contexto raiz (lê .Values.persistence) ou um dict:
  context, component, values (como nos demais helpers)
  persistence  bloco de persistência (padrão: <values>.persistence)
  nameSuffix   sufixo do nome do PVC (ex.: "data", "cache")

Exemplo com dois volumes:
  {{- include "common.pvc" (dict "context" $ "nameSuffix" "data" "persistence" .Values.persistence.data) }}
  {{- include "common.pvc" (dict "context" $ "nameSuffix" "cache" "persistence" .Values.persistence.cache) }}
*/}}

{{/*
Uso interno: resolve os parâmetros. Grava em "out": root, p (bloco de
persistência), name (nome do PVC criado pelo chart) e claimName (existingClaim
ou name).
*/}}
{{- define "common.pvc.resolve" -}}
{{- $in := .params }}{{- $root := $in }}{{- $values := dict }}{{- $p := dict }}{{- $suffix := "" }}
{{- if hasKey $in "context" }}
{{- $root = $in.context }}
{{- $values = get $in "values" | default $root.Values }}
{{- $p = get $in "persistence" | default (get $values "persistence") | default dict }}
{{- $suffix = get $in "nameSuffix" | default "" }}
{{- else }}
{{- $p = get $in.Values "persistence" | default dict }}
{{- end }}
{{- $name := include "common.names.fullname" $in }}
{{- if $suffix }}
{{- $name = printf "%s-%s" $name $suffix | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- $claimName := $name }}
{{- with $p.existingClaim }}
{{- $claimName = tpl . $root }}
{{- end }}
{{- $_ := set .out "root" $root }}
{{- $_ := set .out "p" $p }}
{{- $_ := set .out "name" $name }}
{{- $_ := set .out "claimName" $claimName }}
{{- end }}

{{/*
Uso interno: spec do PVC (também usado em volumeClaimTemplates).
Parâmetros: p, root, name.
*/}}
{{- define "common.pvc.spec" -}}
{{- $p := .p }}{{- $root := .root -}}
accessModes:
  {{- toYaml ($p.accessModes | default (list "ReadWriteOnce")) | nindent 2 }}
{{- with $p.volumeMode }}
volumeMode: {{ . }}
{{- end }}
{{- if $p.storageClass }}
{{- if eq (toString $p.storageClass) "-" }}
storageClassName: ""
{{- else }}
storageClassName: {{ tpl (toString $p.storageClass) $root | quote }}
{{- end }}
{{- else if $p.volumeName }}
storageClassName: ""
{{- end }}
{{- with $p.volumeName }}
volumeName: {{ . | quote }}
{{- end }}
{{- with $p.selector }}
selector:
  {{- toYaml . | nindent 2 }}
{{- end }}
resources:
  requests:
    storage: {{ required (printf "PVC %s: informe persistence.size" .name) $p.size | quote }}
{{- end }}

{{/*
Nome do PVC a montar: existingClaim (com tpl) ou o nome do PVC criado pelo chart.
*/}}
{{- define "common.pvc.claimName" -}}
{{- $r := dict }}{{- $_ := include "common.pvc.resolve" (dict "params" . "out" $r) -}}
{{- $r.claimName }}
{{- end }}

{{/*
PersistentVolumeClaim completo. Não gera nada se persistence.enabled for
false ou se houver existingClaim.

  {{- include "common.pvc" . }}
*/}}
{{- define "common.pvc" -}}
{{- $r := dict }}{{- $_ := include "common.pvc.resolve" (dict "params" . "out" $r) }}
{{- $p := $r.p }}
{{- if and $p.enabled (not $p.existingClaim) -}}
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ $r.name }}
  labels:
    {{- include "common.labels.standard" . | nindent 4 }}
    {{- with $p.labels }}
    {{- include "common.tplvalues.render" (dict "value" . "context" $r.root) | nindent 4 }}
    {{- end }}
  {{- if or $p.keep $p.annotations }}
  annotations:
    {{- if $p.keep }}
    helm.sh/resource-policy: keep
    {{- end }}
    {{- with $p.annotations }}
    {{- include "common.tplvalues.render" (dict "value" . "context" $r.root) | nindent 4 }}
    {{- end }}
  {{- end }}
spec:
  {{- include "common.pvc.spec" (dict "p" $p "root" $r.root "name" $r.name) | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Item de volume do Pod para a persistência. Parâmetros extras (dict):
  name         nome do volume (obrigatório)
  statefulset  true em StatefulSet que usa common.pvc.volumeClaimTemplate

Saída:
  enabled + existingClaim  -> persistentVolumeClaim do existingClaim
  enabled                  -> persistentVolumeClaim do PVC do chart
                              (nada com statefulset: true; o volume vem do
                              volumeClaimTemplate de mesmo nome)
  disabled                 -> emptyDir (com as opções de persistence.emptyDir)

  volumes:
    {{- include "common.pvc.volume" (dict "context" $ "name" "data") | nindent 8 }}
*/}}
{{- define "common.pvc.volume" -}}
{{- $r := dict }}{{- $_ := include "common.pvc.resolve" (dict "params" . "out" $r) }}
{{- $p := $r.p }}
{{- $volName := required "common.pvc.volume: informe name" (get . "name") }}
{{- if and $p.enabled (or $p.existingClaim (not (get . "statefulset"))) -}}
- name: {{ $volName }}
  persistentVolumeClaim:
    claimName: {{ $r.claimName }}
{{- else if not $p.enabled -}}
- name: {{ $volName }}
  {{- with $p.emptyDir }}
  emptyDir:
    {{- toYaml . | nindent 4 }}
  {{- else }}
  emptyDir: {}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Item de volumeClaimTemplates de um StatefulSet. Não gera nada se
persistence.enabled for false ou se houver existingClaim (nesses casos, use
common.pvc.volume com statefulset: true, que gera o volume).
Parâmetro extra (dict): name (nome do template = nome do volume; obrigatório).

O volumeClaimTemplates é imutável: os labels são só os de seleção (que não
mudam entre versões do chart), e mudar storageClass, size, accessModes ou
annotations depois da instalação faz o "helm upgrade" falhar.

  volumeClaimTemplates:
    {{- include "common.pvc.volumeClaimTemplate" (dict "context" $ "name" "data") | nindent 4 }}
*/}}
{{- define "common.pvc.volumeClaimTemplate" -}}
{{- $r := dict }}{{- $_ := include "common.pvc.resolve" (dict "params" . "out" $r) }}
{{- $p := $r.p }}
{{- $volName := required "common.pvc.volumeClaimTemplate: informe name" (get . "name") }}
{{- if and $p.enabled (not $p.existingClaim) -}}
- metadata:
    name: {{ $volName }}
    labels:
      {{- include "common.labels.matchLabels" . | nindent 6 }}
    {{- with $p.annotations }}
    annotations:
      {{- include "common.tplvalues.render" (dict "value" . "context" $r.root) | nindent 6 }}
    {{- end }}
  spec:
    {{- include "common.pvc.spec" (dict "p" $p "root" $r.root "name" (printf "%s-%s" $volName $r.name)) | nindent 4 }}
{{- end }}
{{- end }}
