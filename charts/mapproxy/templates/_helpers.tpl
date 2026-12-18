{{/*
Os helpers do chart delegam para a biblioteca "common".
Mantidos como API pública, para charts que usem o mapproxy como subchart.
*/}}

{{- define "mapproxy.name" -}}
{{- include "common.names.name" . }}
{{- end }}

{{- define "mapproxy.fullname" -}}
{{- include "common.names.fullname" . }}
{{- end }}

{{- define "mapproxy.chart" -}}
{{- include "common.names.chart" . }}
{{- end }}

{{- define "mapproxy.labels" -}}
{{- include "common.labels.standard" . }}
{{- end }}

{{- define "mapproxy.selectorLabels" -}}
{{- include "common.labels.matchLabels" . }}
{{- end }}

{{- define "mapproxy.serviceAccountName" -}}
{{- include "common.names.serviceAccountName" . }}
{{- end }}

{{/*
Caminhos fixos da imagem ndscprm/mapproxy.
  configDir  HOME do container: o MapProxy lê $HOME/mapproxy.yaml
  cacheDir   cache de tiles (MAPPROXY_CACHE_DIR, persistence)
  uwsgiDir   uwsgi.conf lido pelo comando da imagem
A porta 8000 está fixa no uwsgi.conf e no script healthcheck da imagem.
*/}}
{{- define "mapproxy.configDir" -}}
/var/lib/mapproxy/config
{{- end }}

{{- define "mapproxy.cacheDir" -}}
/var/lib/mapproxy/cache
{{- end }}

{{- define "mapproxy.uwsgiDir" -}}
/var/lib/uwsgi
{{- end }}

{{/* Diretório do arquivo com o bloqueio das variáveis mágicas (mapproxy.uwsgiGuard) */}}
{{- define "mapproxy.uwsgiGuardDir" -}}
/etc/mapproxy-uwsgi
{{- end }}

{{- define "mapproxy.port" -}}
8000
{{- end }}

{{/* ConfigMap do chart (mapproxy.yaml, seed.yaml e uwsgi.conf dos values) */}}
{{- define "mapproxy.configMapName" -}}
{{- include "common.names.fullname" . }}-config
{{- end }}

{{/*
Bloqueio das variáveis "mágicas" do uWSGI, carregado por um segundo --ini
depois do uwsgi.conf (o da imagem ou o do usuário). No protocolo uwsgi, o
cliente define as variáveis do pedido, e algumas carregam e executam outro
código (UWSGI_FILE=exec://<comando> executa o comando), usam um arquivo do
container como corpo do pedido (UWSGI_POSTFILE) ou mudam o ambiente do
processo: o pedido recebe 403 antes de chegar ao MapProxy. Vale também para
imagens sem o bloqueio no uwsgi.conf (ndscprm/mapproxy:7.0.0 e anteriores)
e para um uwsgi.conf próprio que não o copie. UWSGI_SCHEME (esquema das URLs)
continua aceita. Repetir as regras do uwsgi.conf da imagem não tem efeito.
*/}}
{{- define "mapproxy.uwsgiGuard" -}}
[uwsgi]
{{- range list "FILE" "SCRIPT" "MODULE" "CALLABLE" "PYHOME" "HOME" "CHDIR" "SETENV" "POSTFILE" "TOUCH_RELOAD" "CACHE_GET" "APPID" }}
route-if-not = empty:${UWSGI_{{ . }}} break:403 Forbidden
{{- end }}
{{- end }}

{{/* Comando do container: o uwsgi.conf e o bloqueio */}}
{{- define "mapproxy.uwsgiArgs" -}}
- uwsgi
- --ini
- {{ include "mapproxy.uwsgiDir" . }}/uwsgi.conf
- --ini
- {{ include "mapproxy.uwsgiGuardDir" . }}/guard.ini
{{- end }}

{{/*
Volume da configuração do MapProxy, montado no HOME (configDir):
  existingConfigMap  o ConfigMap do usuário, inteiro
  config.mapproxy    o ConfigMap do chart (mapproxy.yaml e seed.yaml)
  nenhum             vazio: a imagem gera a configuração de exemplo (só para
                     testes; ver mapproxy.writableDirs)
*/}}
{{- define "mapproxy.configVolume" -}}
{{- if .Values.config.existingConfigMap -}}
- name: config
  configMap:
    name: {{ tpl .Values.config.existingConfigMap . }}
{{- else if .Values.config.mapproxy -}}
- name: config
  configMap:
    name: {{ include "mapproxy.configMapName" . }}
    items:
      - key: mapproxy.yaml
        path: mapproxy.yaml
      {{- if .Values.config.seed }}
      - key: seed.yaml
        path: seed.yaml
      {{- end }}
{{- end }}
{{- end }}

{{/*
Volumes do uWSGI (só no Deployment): o bloqueio (sempre) e o uwsgi.conf
próprio (config.uwsgi ou config.uwsgiFrom), montado no lugar do da imagem.
*/}}
{{- define "mapproxy.uwsgiVolumes" -}}
- name: uwsgi-guard
  configMap:
    name: {{ include "mapproxy.configMapName" . }}
    items:
      - key: guard.ini
        path: guard.ini
{{- $from := .Values.config.uwsgiFrom | default dict }}
{{- with .Values.config }}
{{- if .uwsgi }}
- name: uwsgi
  configMap:
    name: {{ include "mapproxy.configMapName" $ }}
    items:
      - key: uwsgi.conf
        path: uwsgi.conf
{{- else if $from.configMap }}
- name: uwsgi
  configMap:
    name: {{ tpl $from.configMap $ }}
    items:
      - key: {{ $from.key | default "uwsgi.conf" }}
        path: uwsgi.conf
{{- else if $from.secret }}
- name: uwsgi
  secret:
    secretName: {{ tpl $from.secret $ }}
    items:
      - key: {{ $from.key | default "uwsgi.conf" }}
        path: uwsgi.conf
{{- end }}
{{- end }}
{{- end }}

{{- define "mapproxy.uwsgiVolumeMounts" -}}
- name: uwsgi-guard
  mountPath: {{ include "mapproxy.uwsgiGuardDir" . }}
  readOnly: true
{{- $from := .Values.config.uwsgiFrom | default dict }}
{{- if or .Values.config.uwsgi $from.configMap $from.secret }}
- name: uwsgi
  mountPath: {{ include "mapproxy.uwsgiDir" . }}
  readOnly: true
{{- end }}
{{- end }}

{{- define "mapproxy.configVolumeMounts" -}}
{{- if or .Values.config.existingConfigMap .Values.config.mapproxy -}}
- name: config
  mountPath: {{ include "mapproxy.configDir" . }}
  readOnly: true
{{- end }}
{{- end }}

{{/*
Diretórios em que a imagem grava, com o filesystem somente leitura
(common.pod.writableVolumes). Um volume do usuário montado no mesmo caminho
(extraVolumeMounts) substitui o emptyDir.
  /tmp       passwd do nss_wrapper (UID fora do /etc/passwd, como o 1000 da
             imagem e o do OpenShift) e corpos de POST acima de 64 KB
  configDir  só sem configuração (config.mapproxy e existingConfigMap vazios):
             a imagem grava ali a configuração de exemplo, só para testes
*/}}
{{- define "mapproxy.writableDirs" -}}
- name: tmp
  mountPath: /tmp
{{- if not (or .Values.config.existingConfigMap .Values.config.mapproxy) }}
- name: config
  mountPath: {{ include "mapproxy.configDir" . }}
{{- end }}
{{- end }}

{{/*
Variáveis de ambiente do MapProxy, comuns ao Deployment e ao seed.
*/}}
{{- define "mapproxy.env" -}}
- name: MAPPROXY_CACHE_DIR
  value: {{ include "mapproxy.cacheDir" . | quote }}
{{- with (include "common.container.extraEnv" .) }}
{{ . }}
{{- end }}
{{- end }}

{{/*
Probes padrão: o script healthcheck da imagem faz um ping no protocolo uwsgi à
porta local, respondido por um worker (falha se nenhum worker estiver
atendendo). Uma probe tcpSocket só veria a porta aberta pelo master.
Intervalos do README da imagem.
*/}}
{{- define "mapproxy.probes.defaults" -}}
startupProbe:
  exec:
    command:
      - healthcheck
  periodSeconds: 5
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 12
livenessProbe:
  exec:
    command:
      - healthcheck
  periodSeconds: 30
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 3
readinessProbe:
  exec:
    command:
      - healthcheck
  periodSeconds: 10
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 3
{{- end }}

{{/*
Validação dos values. Chama-se no Deployment.
*/}}
{{- define "mapproxy.validate" -}}
{{- if ne (toString .Values.service.type) "ClusterIP" }}
{{- fail (printf "service.type: o MapProxy fala só o protocolo uwsgi e não pode ser exposto para fora do cluster; use ClusterIP com um proxy reverso na frente (recebido %q)" (toString .Values.service.type)) }}
{{- end }}
{{- with .Values.config }}
{{- if and .existingConfigMap (or .mapproxy .seed) }}
{{- fail "config: use config.existingConfigMap ou config.mapproxy/config.seed, não os dois" }}
{{- end }}
{{- if and .seed (not .mapproxy) (not .existingConfigMap) }}
{{- fail "config.seed: informe também config.mapproxy (o seed.yaml usa os caches do mapproxy.yaml)" }}
{{- end }}
{{- $from := .uwsgiFrom | default dict }}
{{- /* o chart sempre cria o ConfigMap <fullname>-config (guard.ini): um
       ConfigMap externo com o mesmo nome seria recusado pelo Helm ou, se for
       do próprio release, sobrescrito */}}
{{- $own := include "mapproxy.configMapName" $ }}
{{- range $key, $name := dict "config.existingConfigMap" .existingConfigMap "config.uwsgiFrom.configMap" $from.configMap }}
{{- if and $name (eq (tpl $name $) $own) }}
{{- fail (printf "%s: %q é o nome do ConfigMap que o próprio chart cria (guard.ini do uWSGI e configuração dos values); renomeie o ConfigMap externo" $key $own) }}
{{- end }}
{{- end }}
{{- if gt (len (compact (list .uwsgi $from.configMap $from.secret))) 1 }}
{{- fail "config: informe só um de config.uwsgi, config.uwsgiFrom.configMap e config.uwsgiFrom.secret" }}
{{- end }}
{{- if .uwsgi }}
{{- if not (regexMatch "(?m)^\\s*socket\\s*=\\s*\\S*:8000\\s*(;.*)?$" .uwsgi) }}
{{- fail "config.uwsgi: mantenha \"socket = 0.0.0.0:8000\" (protocolo uwsgi na porta 8000, usada pelo Service e pelo healthcheck da imagem)" }}
{{- end }}
{{- end }}
{{- end }}
{{- with .Values.seed }}
{{- if .enabled }}
{{- if not $.Values.persistence.enabled }}
{{- fail "seed.enabled: ligue persistence.enabled (sem PVC, o seed gravaria num volume descartado ao fim do Job)" }}
{{- end }}
{{- if not (or $.Values.config.seed $.Values.config.existingConfigMap) }}
{{- fail "seed.enabled: informe config.seed (seed.yaml) ou um config.existingConfigMap que tenha o seed.yaml" }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
