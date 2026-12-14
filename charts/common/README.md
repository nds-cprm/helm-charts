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
| `common.securityContext.pod` | securityContext do pod: defaults `runAsNonRoot: true` e `seccompProfile: RuntimeDefault`, combinados com `podSecurityContext` |
| `common.securityContext.container` | securityContext do container: defaults `allowPrivilegeEscalation: false` e `capabilities.drop: [ALL]`, combinados com `securityContext` |
| `common.annotations.checksum` | anotações `checksum/<arquivo>` com o sha256 de templates do chart (`files`), para fazer rollout quando um ConfigMap ou Secret muda |
| `common.compatibility.isOpenshift` | `"true"` se o cluster expõe `security.openshift.io/v1` |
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

## Segredos (`existingSecret`)

Contrato de values sugerido para um bloco com segredos:

```yaml
auth:
  existingSecret: ""       # Secret já existente (aceita tpl); o chart não cria nenhum
  existingSecretKeys: {}   # chave lógica -> chave no Secret existente, se forem diferentes
  password: ""             # usado quando o chart cria o Secret
```

| Helper | Saída |
|---|---|
| `common.secrets.name` | `existingSecret` (com `tpl`) ou `<fullname>[-component][-nameSuffix]` |
| `common.secrets.key` | chave mapeada em `existingSecretKeys` ou a própria chave |
| `common.secrets.value` | valor informado; senão, o já existente no cluster (`lookup`); senão, gerado (`generate: true`); senão, erro |
| `common.secret` | Secret completo (`entries`: lista de `{key, value, generate, length, description}`, mais `keep`); não gera nada com `existingSecret` |
| `common.secrets.envVar` | item de `env` com `secretKeyRef` (`optional` opcional) |

```yaml
# templates/secret.yaml
{{- include "common.secret" (dict "context" $ "nameSuffix" "auth"
      "existingSecret" .Values.auth.existingSecret
      "entries" (list (dict "key" "password" "value" .Values.auth.password "generate" true))) }}

# no container
{{- $secret := include "common.secrets.name" (dict "context" $ "nameSuffix" "auth" "existingSecret" .Values.auth.existingSecret) }}
{{- $key := include "common.secrets.key" (dict "key" "password" "existingSecret" .Values.auth.existingSecret "existingSecretKeys" .Values.auth.existingSecretKeys) }}
env:
  {{- include "common.secrets.envVar" (dict "name" "DB_PASSWORD" "secretName" $secret "key" $key) | nindent 2 }}
```

**Geração automática e GitOps.** A senha gerada é preservada entre upgrades porque o helper lê o Secret atual do cluster com `lookup`. Fora do cluster (`helm template`, Argo CD), o `lookup` retorna vazio e uma senha nova seria gerada a cada renderização. Por isso:

- a geração só acontece com `generate: true`, decidido pelo chart para cada chave;
- em GitOps, use `existingSecret` (com Sealed Secrets, External Secrets etc.) ou informe os valores.

Com `keep: true`, o Secret sobrevive ao `helm uninstall`, o que é útil para senhas geradas de bancos de dados. Alterações num `existingSecret` não disparam rollout, porque o checksum só enxerga templates do chart.

## Rollout quando a configuração muda

Use `common.annotations.checksum` no template do Pod, no lugar do antigo `rollme: {{ randAlphaNum 5 }}`, que reiniciava os pods a cada upgrade:

```yaml
  template:
    metadata:
      annotations:
        {{- include "common.annotations.checksum" (dict "context" $ "files" (list "configmap.yaml" "secret.yaml")) | nindent 8 }}
```

O cálculo só cobre templates do próprio chart. ConfigMaps externos, ou criados pelo chart pai no caso de um subchart, não entram. Para esses, use `kubectl rollout restart` ou uma anotação em `podAnnotations`.

## securityContext e OpenShift

Nenhum container roda como root. Os helpers `common.securityContext.*` aplicam defaults seguros e combinam com os values chave a chave: cada chave informada substitui a do default inteira. Para adicionar uma capability, repita o `drop: [ALL]`.

Em OpenShift/OKD, `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions` são removidos, porque a SCC `restricted-v2` atribui um UID do range do namespace. Isso permite usar o mesmo values no minikube, onde pode ser preciso fixar `fsGroup`. O controle fica em `global.openshift.adaptSecurityContext`:

| Valor | Comportamento |
|---|---|
| `auto` (padrão) | adapta quando o cluster expõe a API `security.openshift.io/v1` |
| `force` | sempre adapta |
| `disabled` | nunca adapta |

Por ser `global`, o valor definido no chart pai também vale para os subcharts. Com `helm template` fora do cluster, use `--api-versions security.openshift.io/v1` ou `force`. O Argo CD já informa as APIs do cluster de destino.

A imagem precisa ter `USER` numérico diferente de 0 (exigência do `runAsNonRoot` fora do OpenShift) e funcionar com UID arbitrário e grupo 0.

## Recursos completos

O template do chart fica com uma linha, por exemplo `{{- include "common.service" . }}`.

| Helper | Values lidos | Parâmetros extras (dict) |
|---|---|---|
| `common.serviceaccount` | `serviceAccount.{create,name,annotations,automount}` | — |
| `common.service` | `service.{type,port,nodePort,annotations}` | `ports`, `nameSuffix`, `headless` |
| `common.hpa` | `autoscaling.*` | `kind` (padrão `Deployment`) |
| `common.ingress` | `ingress.{enabled,className,annotations,tls,hosts}`; cada path aceita `serviceName`/`servicePort` | `serviceName`, `servicePort` |
| `common.pdb` | `pdb.{enabled,minAvailable,maxUnavailable,unhealthyPodEvictionPolicy}`; sem limites usa `maxUnavailable: 1`; falha se `minAvailable` >= réplicas fixas | — |
| `common.testConnection` | `service.port` | `port`, `path`, `image` |

## Regras de evolução

- **Toda mudança passa pelo teste de saída de referência** em [test/common](../../test/common/README.md). Helper novo precisa ser usado no `fixture/` e, se tiver modos novos, ganhar um cenário.

- **Só mudanças aditivas.** O chart pai e os subcharts compartilham o mesmo espaço de nomes de `define`. Se o geoserver e o nginx embutirem versões diferentes da `common`, uma sobrescreve a outra. Para mudar o comportamento de um helper, crie um helper novo.
- **Nunca altere `common.labels.matchLabels`.** Isso quebra o `helm upgrade` de releases existentes.
- Ao migrar um chart, compare a renderização antes e depois: o resultado deve ser idêntico.
