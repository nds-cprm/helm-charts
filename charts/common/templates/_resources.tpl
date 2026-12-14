{{/*
=============================================================================
 Recursos completos
=============================================================================
Cada helper gera um manifesto inteiro, ou nada quando o recurso está
desabilitado nos values. No chart, o arquivo do template fica com uma linha:

  {{- include "common.service" . }}
  {{- include "common.hpa" (dict "context" $ "component" "slave" "values" .Values.slave "kind" "StatefulSet") }}
*/}}

{{/*
ServiceAccount. Values: serviceAccount.{create,name,annotations,automount}.
*/}}
{{- define "common.serviceaccount" -}}
{{- $root := . }}{{- if hasKey . "context" }}{{- $root = .context }}{{- end -}}
{{- $sa := $root.Values.serviceAccount | default dict }}
{{- if $sa.create -}}
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ include "common.names.serviceAccountName" $root }}
  labels:
    {{- include "common.labels.standard" $root | nindent 4 }}
  {{- with $sa.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- if hasKey $sa "automount" }}
automountServiceAccountToken: {{ $sa.automount }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Service. Values: <values>.service.{type,port,nodePort,annotations}.
Parâmetros opcionais (dict):
  ports      lista de {name, port, targetPort, protocol, nodePort};
             padrão: uma porta "http" em service.port -> targetPort "http"
  nameSuffix sufixo do nome (ex.: "hl")
  headless   true para clusterIP: None
*/}}
{{- define "common.service" -}}
{{- $root := . }}{{- $values := .Values }}{{- $params := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = .values | default $root.Values }}{{- $params = . }}{{- end -}}
{{- $svc := $values.service | default dict }}
{{- $ports := $params.ports | default (list (dict "name" "http" "port" $svc.port "targetPort" "http" "nodePort" $svc.nodePort)) }}
{{- $name := include "common.names.fullname" . }}
{{- if $params.nameSuffix }}
{{- $name = printf "%s-%s" $name $params.nameSuffix | trunc 63 | trimSuffix "-" }}
{{- end -}}
apiVersion: v1
kind: Service
metadata:
  name: {{ $name }}
  labels:
    {{- include "common.labels.standard" . | nindent 4 }}
  {{- with $svc.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  {{- if $params.headless }}
  clusterIP: None
  {{- else }}
  type: {{ $svc.type | default "ClusterIP" }}
  {{- end }}
  ports:
    {{- range $ports }}
    - port: {{ .port }}
      targetPort: {{ .targetPort | default .name }}
      protocol: {{ .protocol | default "TCP" }}
      name: {{ .name }}
      {{- if and .nodePort (not $params.headless) }}
      nodePort: {{ .nodePort }}
      {{- end }}
    {{- end }}
  selector:
    {{- include "common.labels.matchLabels" . | nindent 4 }}
{{- end }}

{{/*
HorizontalPodAutoscaler (autoscaling/v2).
Values: <values>.autoscaling.{enabled,minReplicas,maxReplicas,
        targetCPUUtilizationPercentage,targetMemoryUtilizationPercentage}.
Parâmetro opcional: kind (padrão "Deployment").
*/}}
{{- define "common.hpa" -}}
{{- $root := . }}{{- $values := .Values }}{{- $params := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = .values | default $root.Values }}{{- $params = . }}{{- end -}}
{{- $as := $values.autoscaling | default dict }}
{{- if $as.enabled -}}
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: {{ include "common.names.fullname" . }}
  labels:
    {{- include "common.labels.standard" . | nindent 4 }}
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: {{ $params.kind | default "Deployment" }}
    name: {{ include "common.names.fullname" . }}
  minReplicas: {{ $as.minReplicas }}
  maxReplicas: {{ $as.maxReplicas }}
  metrics:
    {{- if $as.targetCPUUtilizationPercentage }}
    - type: Resource
      resource:
        name: cpu
        target:
          type: Utilization
          averageUtilization: {{ $as.targetCPUUtilizationPercentage }}
    {{- end }}
    {{- if $as.targetMemoryUtilizationPercentage }}
    - type: Resource
      resource:
        name: memory
        target:
          type: Utilization
          averageUtilization: {{ $as.targetMemoryUtilizationPercentage }}
    {{- end }}
{{- end }}
{{- end }}

{{/*
Ingress (networking.k8s.io/v1).
Values: <values>.ingress.{enabled,className,annotations,tls,hosts}, onde
  hosts: [{host, paths: [{path, pathType, serviceName, servicePort}]}]
serviceName/servicePort por path são opcionais: o padrão é o Service do
componente (fullname) na porta <values>.service.port. servicePort aceita número
ou nome da porta.
Parâmetros opcionais (dict): serviceName, servicePort (padrões do chart).
*/}}
{{- define "common.ingress" -}}
{{- $root := . }}{{- $values := .Values }}{{- $params := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = .values | default $root.Values }}{{- $params = . }}{{- end -}}
{{- $ing := $values.ingress | default dict }}
{{- if $ing.enabled }}
{{- $fullName := include "common.names.fullname" . }}
{{- $svc := $values.service | default dict }}
{{- $defaultName := $params.serviceName | default $fullName }}
{{- $defaultPort := $params.servicePort | default $svc.port -}}
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ $fullName }}
  labels:
    {{- include "common.labels.standard" . | nindent 4 }}
  {{- with $ing.annotations }}
  annotations:
    {{- include "common.tplvalues.render" (dict "value" . "context" $root) | nindent 4 }}
  {{- end }}
spec:
  {{- if $ing.className }}
  ingressClassName: {{ $ing.className }}
  {{- end }}
  {{- if $ing.tls }}
  tls:
    {{- range $ing.tls }}
    - hosts:
        {{- range .hosts }}
        - {{ tpl . $root | quote }}
        {{- end }}
      secretName: {{ .secretName }}
    {{- end }}
  {{- end }}
  rules:
    {{- range $ing.hosts }}
    - host: {{ tpl (.host | default "") $root | quote }}
      http:
        paths:
          {{- range .paths }}
          {{- $port := .servicePort | default $defaultPort }}
          - path: {{ .path }}
            pathType: {{ .pathType | default "ImplementationSpecific" }}
            backend:
              service:
                name: {{ .serviceName | default $defaultName }}
                port:
                  {{- if kindIs "string" $port }}
                  name: {{ $port }}
                  {{- else }}
                  number: {{ $port }}
                  {{- end }}
          {{- end }}
    {{- end }}
{{- end }}
{{- end }}

{{/*
Pod de teste do "helm test": faz um wget no Service.
Parâmetros opcionais (dict): port (padrão <values>.service.port),
path (padrão ""), image (padrão "busybox").
*/}}
{{- define "common.testConnection" -}}
{{- $root := . }}{{- $values := .Values }}{{- $params := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = .values | default $root.Values }}{{- $params = . }}{{- end -}}
{{- $fullName := include "common.names.fullname" . }}
{{- $port := $params.port | default ($values.service | default dict).port -}}
apiVersion: v1
kind: Pod
metadata:
  name: "{{ $fullName }}-test-connection"
  labels:
    {{- include "common.labels.standard" . | nindent 4 }}
  annotations:
    "helm.sh/hook": test
spec:
  containers:
    - name: wget
      image: {{ $params.image | default "busybox" }}
      command: ['wget']
      args: ['{{ $fullName }}:{{ $port }}{{ $params.path | default "" }}']
  restartPolicy: Never
{{- end }}
