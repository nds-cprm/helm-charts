{{/*
Os helpers do chart delegam para a biblioteca "common".
Mantidos como API pública, para charts que usem o sqlserver como subchart.
*/}}

{{- define "sqlserver.name" -}}
{{- include "common.names.name" . }}
{{- end }}

{{- define "sqlserver.fullname" -}}
{{- include "common.names.fullname" . }}
{{- end }}

{{- define "sqlserver.chart" -}}
{{- include "common.names.chart" . }}
{{- end }}

{{- define "sqlserver.labels" -}}
{{- include "common.labels.standard" . }}
{{- end }}

{{- define "sqlserver.selectorLabels" -}}
{{- include "common.labels.matchLabels" . }}
{{- end }}

{{- define "sqlserver.serviceAccountName" -}}
{{- include "common.names.serviceAccountName" . }}
{{- end }}

{{/*
Nome do Secret com a senha do sa (auth.existingSecret ou <fullname>).
*/}}
{{- define "sqlserver.secretName" -}}
{{- include "common.secrets.name" (dict "context" . "existingSecret" .Values.auth.existingSecret) }}
{{- end }}

{{/*
Chave da senha do sa no Secret.
*/}}
{{- define "sqlserver.secretKey" -}}
{{- include "common.secrets.key" (dict "key" "sa-password" "existingSecret" .Values.auth.existingSecret "existingSecretKeys" .Values.auth.existingSecretKeys) }}
{{- end }}

{{/*
Chave da senha do login de auth.username no Secret.
*/}}
{{- define "sqlserver.userSecretKey" -}}
{{- include "common.secrets.key" (dict "key" "password" "existingSecret" .Values.auth.existingSecret "existingSecretKeys" .Values.auth.existingSecretKeys) }}
{{- end }}

{{/*
Login criado na primeira subida (auth.username, fora o sa).
*/}}
{{- define "sqlserver.username" -}}
{{- if and .Values.auth.username (ne (lower (toString .Values.auth.username)) "sa") }}
{{- .Values.auth.username }}
{{- end }}
{{- end }}

{{/*
ConfigMap montado em /mssql-server-setup-scripts.d (vazio: nenhum).
*/}}
{{- define "sqlserver.initdbConfigMap" -}}
{{- if .Values.initdb.scriptsConfigMap }}
{{- tpl .Values.initdb.scriptsConfigMap . }}
{{- else if .Values.initdb.scripts }}
{{- include "common.names.fullname" . }}-initdb
{{- end }}
{{- end }}

{{/*
Senha gerada para o sa. O SQL Server exige pelo menos 8 caracteres de 3 das 4
classes (maiúsculas, minúsculas, dígitos e símbolos), e o randAlphaNum da
common pode sair sem dígito: o sufixo garante as três classes.
*/}}
{{- define "sqlserver.generatedPassword" -}}
{{- printf "%s%s%s%s" (randAlphaNum 18) (randAlpha 2 | upper) (randAlpha 2 | lower) (randNumeric 2) }}
{{- end }}

{{/*
Valida as senhas informadas nos values (as geradas já atendem), para o erro
aparecer no render e não como pod reiniciando ou login não criado.
Parâmetros (dict): value, name (value nos values).
*/}}
{{- define "sqlserver.validatePassword" -}}
{{- $pw := toString (.value | default "") }}
{{- if $pw }}
{{- $classes := 0 }}
{{- range $re := list "[A-Z]" "[a-z]" "[0-9]" "[^A-Za-z0-9]" }}
{{- if regexMatch $re $pw }}{{ $classes = add1 $classes }}{{ end }}
{{- end }}
{{- if or (lt (len $pw) 8) (lt $classes 3) }}
{{- fail (printf "%s: o SQL Server exige pelo menos 8 caracteres de 3 das 4 classes (maiúsculas, minúsculas, dígitos e símbolos)" .name) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Validações dos values.
*/}}
{{- define "sqlserver.validate" -}}
{{- /* Sem alta disponibilidade: mais de uma réplica seriam bancos independentes atrás do mesmo Service */}}
{{- if gt (int .Values.replicaCount) 1 }}
{{- fail (printf "replicaCount: o chart roda uma instância só (0 ou 1), recebido %v" .Values.replicaCount) }}
{{- end }}
{{- if not .Values.acceptEula }}
{{- fail "acceptEula: a imagem do SQL Server só sobe com a licença aceita (ACCEPT_EULA=Y). Leia https://go.microsoft.com/fwlink/?linkid=857698 e use acceptEula: true" }}
{{- end }}
{{- if and .Values.auth.username (not .Values.auth.database) }}
{{- fail "auth.username: a imagem só cria o login junto com o banco; informe também auth.database" }}
{{- end }}
{{- if not .Values.auth.existingSecret }}
{{- include "sqlserver.validatePassword" (dict "value" .Values.auth.saPassword "name" "auth.saPassword") }}
{{- if include "sqlserver.username" . }}
{{- include "sqlserver.validatePassword" (dict "value" .Values.auth.password "name" "auth.password") }}
{{- end }}
{{- end }}
{{- range $file, $_ := .Values.initdb.scripts }}
{{- if not (hasSuffix ".sql" $file) }}
{{- fail (printf "initdb.scripts: %q precisa terminar em .sql (a imagem roda cada arquivo com o sqlcmd)" $file) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Probes padrão.
  startup e liveness: porta TCP (barata; o SQL Server abre a porta antes de
    terminar a recuperação dos bancos)
  readiness: "SELECT 1" pelo sqlcmd, com a senha do sa (SQLCMDPASSWORD)
*/}}
{{- define "sqlserver.probes.defaults" -}}
startupProbe:
  tcpSocket:
    port: tds
  periodSeconds: 5
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 60
livenessProbe:
  tcpSocket:
    port: tds
  periodSeconds: 10
  timeoutSeconds: 5
  successThreshold: 1
  failureThreshold: 6
readinessProbe:
  exec:
    command:
      - /opt/mssql-tools18/bin/sqlcmd
      - -S
      - "127.0.0.1,{{ .Values.containerPort }}"
      - -U
      - sa
      - -C
      - -l
      - "5"
      - -b
      - -Q
      - SELECT 1
  periodSeconds: 10
  timeoutSeconds: 10
  successThreshold: 1
  failureThreshold: 3
{{- end }}

{{/*
Diretórios em que a imagem grava, além dos dados, com o filesystem somente
leitura (common.pod.writableVolumes). Um volume do usuário montado no mesmo
caminho (extraVolumeMounts) substitui o emptyDir.
*/}}
{{- define "sqlserver.writableDirs" -}}
- name: tmp
  mountPath: /tmp
{{- end }}
