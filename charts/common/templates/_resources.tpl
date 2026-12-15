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
ServiceAccount. Values: serviceAccount.{create,name,annotations (tpl),automount}.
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
    {{- include "common.tplvalues.render" (dict "value" . "context" $root) | nindent 4 }}
  {{- end }}
{{- if hasKey $sa "automount" }}
automountServiceAccountToken: {{ $sa.automount }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Service. Values: <values>.service.{type,port,nodePort,annotations (tpl)} e, opcionais:
  clusterIP                       IP fixo do Service (não vale para headless)
  sessionAffinity                 None | ClientIP
  sessionAffinityConfig           ex.: {clientIP: {timeoutSeconds: 3600}}
  internalTrafficPolicy           Cluster | Local
  externalTrafficPolicy           Cluster | Local (só NodePort/LoadBalancer;
                                  Local preserva o IP de origem do cliente)
  loadBalancerClass               (só LoadBalancer)
  loadBalancerIP                  (só LoadBalancer; obsoleto no Kubernetes,
                                  prefira a anotação do provedor)
  loadBalancerSourceRanges        lista de CIDRs liberados (só LoadBalancer)
  allocateLoadBalancerNodePorts   (só LoadBalancer)
  ipFamilyPolicy, ipFamilies      dual-stack
  publishNotReadyAddresses        inclui pods não prontos no DNS
Campos que não se aplicam ao tipo do Service são omitidos (a API os recusaria).
O headless só recebe ipFamilyPolicy, ipFamilies e publishNotReadyAddresses.
Parâmetros opcionais (dict):
  ports      lista de {name, port, targetPort, protocol, nodePort};
             padrão: uma porta <portName> em service.port -> targetPort <portName>
  portName   nome da porta principal do container (padrão "http"). Use o nome
             do protocolo quando não for HTTP (ex.: "tds", "amqp", "postgresql");
             o container precisa declarar a porta com o mesmo nome.
  nameSuffix sufixo do nome (ex.: "hl")
  headless   true para clusterIP: None
  publishNotReadyAddresses  substitui o value (ex.: true no headless de um
             StatefulSet, para os pares se encontrarem antes de ficarem prontos)
*/}}
{{- define "common.service" -}}
{{- $root := . }}{{- $values := dict }}{{- $params := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- $params = . }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- $svc := $values.service | default dict }}
{{- $name := include "common.names.fullname" . }}
{{- if $params.nameSuffix }}
{{- $name = printf "%s-%s" $name $params.nameSuffix | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- $ports := $params.ports }}
{{- if not $ports }}
{{- $portName := get $params "portName" | default "http" }}
{{- $ports = list (dict "name" $portName "port" (required (printf "Service %s: informe service.port" $name) $svc.port) "targetPort" $portName "nodePort" $svc.nodePort) }}
{{- end }}
{{- range $ports }}
{{- if not .port }}
{{- fail (printf "Service %s: a porta %q precisa de port" $name (toString (.name | default ""))) }}
{{- end }}
{{- end -}}
apiVersion: v1
kind: Service
metadata:
  name: {{ $name }}
  labels:
    {{- include "common.labels.standard" . | nindent 4 }}
  {{- with $svc.annotations }}
  annotations:
    {{- include "common.tplvalues.render" (dict "value" . "context" $root) | nindent 4 }}
  {{- end }}
spec:
  {{- $type := $svc.type | default "ClusterIP" }}
  {{- if $params.headless }}
  clusterIP: None
  {{- else }}
  type: {{ $type }}
  {{- with $svc.clusterIP }}
  clusterIP: {{ . }}
  {{- end }}
  {{- with $svc.sessionAffinity }}
  sessionAffinity: {{ . }}
  {{- end }}
  {{- with $svc.sessionAffinityConfig }}
  sessionAffinityConfig:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with $svc.internalTrafficPolicy }}
  internalTrafficPolicy: {{ . }}
  {{- end }}
  {{- if has $type (list "NodePort" "LoadBalancer") }}
  {{- with $svc.externalTrafficPolicy }}
  externalTrafficPolicy: {{ . }}
  {{- end }}
  {{- end }}
  {{- if eq $type "LoadBalancer" }}
  {{- with $svc.loadBalancerClass }}
  loadBalancerClass: {{ . }}
  {{- end }}
  {{- with $svc.loadBalancerIP }}
  loadBalancerIP: {{ . }}
  {{- end }}
  {{- with $svc.loadBalancerSourceRanges }}
  loadBalancerSourceRanges:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- if hasKey $svc "allocateLoadBalancerNodePorts" }}
  allocateLoadBalancerNodePorts: {{ $svc.allocateLoadBalancerNodePorts }}
  {{- end }}
  {{- end }}
  {{- end }}
  {{- with $svc.ipFamilyPolicy }}
  ipFamilyPolicy: {{ . }}
  {{- end }}
  {{- with $svc.ipFamilies }}
  ipFamilies:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- $publish := $svc.publishNotReadyAddresses }}
  {{- if hasKey $params "publishNotReadyAddresses" }}{{- $publish = $params.publishNotReadyAddresses }}{{- end }}
  {{- if $publish }}
  publishNotReadyAddresses: true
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
minReplicas tem padrão 1; maxReplicas é obrigatório e não pode ser menor que
minReplicas.
Parâmetro opcional: kind (padrão "Deployment").
*/}}
{{- define "common.hpa" -}}
{{- $root := . }}{{- $values := dict }}{{- $params := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- $params = . }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- $as := $values.autoscaling | default dict }}
{{- if $as.enabled }}
{{- $hpaName := include "common.names.fullname" . }}
{{- $min := $as.minReplicas | default 1 | int }}
{{- $max := required (printf "HPA %s: informe autoscaling.maxReplicas" $hpaName) $as.maxReplicas | int }}
{{- if lt $max $min }}
{{- fail (printf "HPA %s: autoscaling.maxReplicas (%d) menor que minReplicas (%d)" $hpaName $max $min) }}
{{- end -}}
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
  minReplicas: {{ $min }}
  maxReplicas: {{ $max }}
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
Ingress (networking.k8s.io/v1). annotations, className, hosts e tls (hosts e
secretName) passam por "tpl".
Values: <values>.ingress.{enabled,className,annotations,tls,hosts}, onde
  hosts: [{host, paths: [{path, pathType, serviceName, servicePort}]}]
Host sem paths usa path "/"; path sem "path" também usa "/".
serviceName/servicePort por path são opcionais: o padrão é o Service do
componente (fullname) na porta <values>.service.port. servicePort aceita número
ou nome da porta.
Parâmetros opcionais (dict): serviceName, servicePort (padrões do chart).
*/}}
{{- define "common.ingress" -}}
{{- $root := . }}{{- $values := dict }}{{- $params := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- $params = . }}{{- else }}{{- $values = .Values }}{{- end -}}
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
  ingressClassName: {{ tpl (toString $ing.className) $root }}
  {{- end }}
  {{- if $ing.tls }}
  tls:
    {{- range $ing.tls }}
    - hosts:
        {{- range .hosts }}
        - {{ tpl . $root | quote }}
        {{- end }}
      secretName: {{ tpl (toString .secretName) $root }}
    {{- end }}
  {{- end }}
  rules:
    {{- range $ing.hosts }}
    - host: {{ tpl (.host | default "") $root | quote }}
      http:
        paths:
          {{- range (.paths | default (list (dict "path" "/"))) }}
          {{- $port := .servicePort | default $defaultPort }}
          {{- if not $port }}
          {{- fail (printf "Ingress %s: informe service.port ou servicePort no path %q" $fullName (toString (.path | default "/"))) }}
          {{- end }}
          - path: {{ .path | default "/" }}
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
Pod de teste do "helm test": faz um wget no Service (HTTP) ou, com tcp: true,
só abre uma conexão TCP (nc -z), para portas que não falam HTTP.
Parâmetros opcionais (dict): port (padrão <values>.service.port),
path (padrão "", só HTTP), tcp (padrão false), image (padrão "docker.io/library/busybox:1.38"),
resources (padrão: requests 10m/16Mi, limits 100m/32Mi, para namespaces com
ResourceQuota; {} omite o bloco).
Roda como não-root (UID 65534 fora do OpenShift) e com filesystem somente leitura.
Usa os mesmos imagePullSecrets do chart (necessário com global.imageRegistry
apontando para um mirror privado).
Labels: não leva app.kubernetes.io/name, para não casar com o selector do
Service, do PDB e do Deployment (senão o pod de teste viraria endpoint do
Service durante o teste); usa app.kubernetes.io/component: test (ou
<componente>-test).
*/}}
{{- define "common.testConnection" -}}
{{- $root := . }}{{- $values := dict }}{{- $params := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- $params = . }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- $fullName := include "common.names.fullname" . }}
{{- $port := $params.port | default ($values.service | default dict).port }}
{{- $component := get $params "component" | default "" -}}
apiVersion: v1
kind: Pod
metadata:
  name: "{{ $fullName }}-test-connection"
  labels:
    helm.sh/chart: {{ include "common.names.chart" $root }}
    app.kubernetes.io/instance: {{ $root.Release.Name }}
    app.kubernetes.io/component: {{ ternary (printf "%s-test" $component) "test" (ne $component "") }}
    {{- with (include "common.labels.version" $root) }}
    app.kubernetes.io/version: {{ . | quote }}
    {{- end }}
    app.kubernetes.io/managed-by: {{ $root.Release.Service }}
  annotations:
    "helm.sh/hook": test
spec:
  automountServiceAccountToken: false
  {{- with (include "common.pod.imagePullSecrets" .) }}
  {{- . | nindent 2 }}
  {{- end }}
  {{- /* UID fixo só fora do OpenShift: lá a adaptação o remove e a SCC atribui. */}}
  securityContext:
    {{- include "common.securityContext.pod" (dict "context" $root "podSecurityContext" (dict "runAsUser" 65534 "runAsGroup" 65534)) | nindent 4 }}
  containers:
    - name: {{ ternary "nc" "wget" (eq (toString (get $params "tcp")) "true") }}
      image: {{ include "common.images.globalRegistry" (dict "context" $root "image" ($params.image | default "docker.io/library/busybox:1.38")) }}
      securityContext:
        {{- include "common.securityContext.container" (dict "context" $root "securityContext" (dict "readOnlyRootFilesystem" true)) | nindent 8 }}
      {{- with (include "common.resources.auxiliary" (dict "params" $params)) }}
      resources:
        {{- . | nindent 8 }}
      {{- end }}
      {{- if eq (toString (get $params "tcp")) "true" }}
      command: ['nc']
      args: ['-z', '-w', '5', '{{ $fullName }}', '{{ $port }}']
      {{- else }}
      command: ['wget']
      args: ['-q', '-O', '/dev/null', '{{ $fullName }}:{{ $port }}{{ $params.path | default "" }}']
      {{- end }}
  restartPolicy: Never
{{- end }}

{{/*
PodDisruptionBudget (policy/v1).
Values: <values>.pdb.{enabled,minAvailable,maxUnavailable,unhealthyPodEvictionPolicy}
  - minAvailable / maxUnavailable: número ou porcentagem ("50%"); informe só um.
  - sem nenhum dos dois: maxUnavailable: 1 (nunca bloqueia o drain de nós).
  - unhealthyPodEvictionPolicy: IfHealthyBudget | AlwaysAllow (opcional).
Falha na renderização se minAvailable for >= réplicas fixas (<values>.replicaCount
sem autoscaling): um PDB assim impede o drain de nós e trava upgrades do cluster
(ex.: atualização do OpenShift).
*/}}
{{- define "common.pdb" -}}
{{- $root := . }}{{- $values := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- $pdb := $values.pdb | default dict }}
{{- if $pdb.enabled }}
{{- $min := $pdb.minAvailable }}
{{- $max := $pdb.maxUnavailable }}
{{- $hasMin := not (or (kindIs "invalid" $min) (eq (toString $min) "")) }}
{{- $hasMax := not (or (kindIs "invalid" $max) (eq (toString $max) "")) }}
{{- if and $hasMin $hasMax }}
{{- fail "pdb: informe apenas um de minAvailable ou maxUnavailable" }}
{{- end }}
{{- $as := $values.autoscaling | default dict }}
{{- if and $hasMin (not (contains "%" (toString $min))) (not $as.enabled) (not (kindIs "invalid" $values.replicaCount)) }}
{{- if ge (int $min) (int $values.replicaCount) }}
{{- fail (printf "pdb.minAvailable (%v) >= replicaCount (%v): o PDB impediria o drain de nós. Aumente replicaCount ou use maxUnavailable." $min $values.replicaCount) }}
{{- end }}
{{- end -}}
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ include "common.names.fullname" . }}
  labels:
    {{- include "common.labels.standard" . | nindent 4 }}
spec:
  {{- if $hasMin }}
  minAvailable: {{ $min }}
  {{- else }}
  maxUnavailable: {{ ternary $max 1 $hasMax }}
  {{- end }}
  {{- with $pdb.unhealthyPodEvictionPolicy }}
  unhealthyPodEvictionPolicy: {{ . }}
  {{- end }}
  selector:
    matchLabels:
      {{- include "common.labels.matchLabels" . | nindent 6 }}
{{- end }}
{{- end }}
