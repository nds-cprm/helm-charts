{{/*
=============================================================================
 Extensões do Pod e do container definidas pelo usuário
=============================================================================
Os helpers de lista (volumes, volumeMounts, env, envFrom) retornam só os itens
("- ..."), sem a chave, para o chart combinar com os próprios itens:

      volumes:
        - name: config
          configMap:
            name: minha-config
        {{- with (include "common.pod.extraVolumes" .) }}
        {{- . | nindent 8 }}
        {{- end }}

Todos os valores passam por "tpl", então podem referenciar o release:
  extraEnvFrom:
    - secretRef:
        name: "{{ .Release.Name }}-credenciais"
*/}}

{{/*
hostAliases (entradas extras no /etc/hosts do Pod).
Values: <values>.extraHosts (lista de HostAlias: ip, hostnames).
Retorna o bloco completo, incluindo a chave "hostAliases:".
*/}}
{{- define "common.pod.hostAliases" -}}
{{- $root := . }}{{- $values := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- with $values.extraHosts -}}
hostAliases:
  {{- include "common.tplvalues.render" (dict "value" . "context" $root) | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Itens de volumes extras. Values: <values>.extraVolumes (lista de Volume).
*/}}
{{- define "common.pod.extraVolumes" -}}
{{- $root := . }}{{- $values := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- with $values.extraVolumes }}
{{- include "common.tplvalues.render" (dict "value" . "context" $root) }}
{{- end }}
{{- end }}

{{/*
Itens de volumeMounts extras. Values: <values>.extraVolumeMounts (lista de VolumeMount).
*/}}
{{- define "common.container.extraVolumeMounts" -}}
{{- $root := . }}{{- $values := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- with $values.extraVolumeMounts }}
{{- include "common.tplvalues.render" (dict "value" . "context" $root) }}
{{- end }}
{{- end }}

{{/*
Itens de variáveis de ambiente extras. Values: <values>.extraEnv, lista de
EnvVar no formato do Kubernetes (aceita valueFrom de ConfigMap/Secret):

  extraEnv:
    - name: LOG_LEVEL
      value: debug
    - name: DB_PASSWORD
      valueFrom:
        secretKeyRef:
          name: db-credenciais
          key: password

Valores numéricos ou booleanos em "value" são convertidos para string, como o
Kubernetes exige.
*/}}
{{- define "common.container.extraEnv" -}}
{{- $root := . }}{{- $values := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- $env := list }}
{{- range $values.extraEnv }}
{{- if hasKey . "value" }}
{{- $env = append $env (merge (dict "value" (toString .value)) .) }}
{{- else }}
{{- $env = append $env . }}
{{- end }}
{{- end }}
{{- with $env }}
{{- include "common.tplvalues.render" (dict "value" . "context" $root) }}
{{- end }}
{{- end }}

{{/*
Itens de envFrom extras (carrega todas as chaves de ConfigMaps/Secrets como
variáveis de ambiente). Values: <values>.extraEnvFrom (lista de EnvFromSource):

  extraEnvFrom:
    - configMapRef:
        name: app-config
    - secretRef:
        name: app-secrets
      prefix: APP_
*/}}
{{- define "common.container.extraEnvFrom" -}}
{{- $root := . }}{{- $values := dict }}
{{- if hasKey . "context" }}{{- $root = .context }}{{- $values = get . "values" | default $root.Values }}{{- else }}{{- $values = .Values }}{{- end -}}
{{- with $values.extraEnvFrom }}
{{- include "common.tplvalues.render" (dict "value" . "context" $root) }}
{{- end }}
{{- end }}
