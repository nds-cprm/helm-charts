# common

Biblioteca (`type: library`) de helpers compartilhados pelos charts deste repositório.
Não gera recursos sozinha. Cada chart a declara como dependência:

```yaml
dependencies:
  - name: common
    version: 0.2.0
    repository: file://../common
```

## Convenção de chamada

Todo helper aceita:

- o **contexto raiz**, em charts de um só componente: `include "common.names.fullname" .`
- um **dict**, em charts com vários componentes:
  `include "common.names.fullname" (dict "context" $ "component" "master" "values" .Values.master)`
  - `context`: contexto raiz (obrigatório)
  - `component`: sufixo do nome e label `app.kubernetes.io/component` (opcional)
  - `values`: bloco de values do componente (opcional, padrão `.Values`)

## Helpers

| Helper | Saída |
|---|---|
| `common.names.name` | nome do chart ou `nameOverride` |
| `common.names.fullname` | `<release>-<chart>[-<component>]`, respeita `fullnameOverride` |
| `common.names.chart` | valor do label `helm.sh/chart` |
| `common.names.serviceAccountName` | nome da ServiceAccount (`serviceAccount.create/name`) |
| `common.labels.standard` | labels padrão do Helm |
| `common.labels.matchLabels` | labels de seleção (**imutáveis** em Deployment/StatefulSet) |
| `common.images.image` | `[registry/]repository(:tag\|@digest)`; a tag padrão é o `appVersion` |
| `common.pod.imagePullSecrets` | bloco `imagePullSecrets` (aceita nomes ou objetos) |
| `common.pod.scheduling` | `nodeSelector`, `affinity`, `tolerations`, `topologySpreadConstraints`, `priorityClassName` |
| `common.tplvalues.render` | renderiza um value aplicando `tpl` |
| `common.pod.hostAliases` | bloco `hostAliases` a partir do value `extraHosts` |
| `common.pod.extraVolumes` | itens de `extraVolumes` |
| `common.container.extraVolumeMounts` | itens de `extraVolumeMounts` |
| `common.container.extraEnv` | itens de `extraEnv` (EnvVar; aceita `valueFrom` de ConfigMap/Secret; `value` convertido para string) |
| `common.container.extraEnvFrom` | itens de `extraEnvFrom` (`configMapRef`/`secretRef`) |

Os fragmentos de Pod saem vazios quando não há valores. Use-os com `with` para não gerar linhas em branco:

```yaml
    spec:
      {{- with (include "common.pod.scheduling" .) }}
      {{- . | nindent 6 }}
      {{- end }}
```

Os helpers `extra*` retornam só os itens da lista, sem a chave, para que o chart possa combinar os próprios itens com os do usuário:

```yaml
      volumes:
        - name: config
          configMap:
            name: {{ include "common.names.fullname" . }}
        {{- with (include "common.pod.extraVolumes" .) }}
        {{- . | nindent 8 }}
        {{- end }}
      containers:
        - name: app
          {{- with (include "common.container.extraEnv" .) }}
          env:
            {{- . | nindent 12 }}
          {{- end }}
```

Todos os valores passam por `tpl`. Por exemplo, `secretRef: {name: "{{ .Release.Name }}-secrets"}` funciona.

## Recursos completos

O template do chart fica com uma linha, por exemplo `{{- include "common.service" . }}`.

| Helper | Values lidos | Parâmetros extras (dict) |
|---|---|---|
| `common.serviceaccount` | `serviceAccount.{create,name,annotations,automount}` | — |
| `common.service` | `service.{type,port,nodePort,annotations}` | `ports`, `nameSuffix`, `headless` |
| `common.hpa` | `autoscaling.*` | `kind` (padrão `Deployment`) |
| `common.ingress` | `ingress.{enabled,className,annotations,tls,hosts}`; cada path aceita `serviceName`/`servicePort` | `serviceName`, `servicePort` |
| `common.testConnection` | `service.port` | `port`, `path`, `image` |

## Regras de evolução

- **Só mudanças aditivas.** O chart pai e os subcharts compartilham o mesmo espaço de nomes de `define`. Se o geoserver e o nginx embutirem versões diferentes da `common`, uma sobrescreve a outra. Para mudar o comportamento de um helper, crie um helper novo.
- **Nunca altere `common.labels.matchLabels`.** Isso quebra o `helm upgrade` de releases existentes.
- Ao migrar um chart, compare a renderização antes e depois: o resultado deve ser idêntico.
