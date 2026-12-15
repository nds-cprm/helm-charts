# Chart Helm do Nginx

![Imagem do nginx](https://nginx.org/nginx.png)

Este chart implanta o Nginx no Kubernetes com a imagem [`nginx/nginx-unprivileged`](https://github.com/nginx/docker-nginx-unprivileged), que roda sem root e escuta na porta 8080.

## Pré-requisitos

* Helm 3.
* Kubernetes 1.23 ou mais recente. Testado no minikube (namespace com Pod Security `restricted`) e no OpenShift/OKD (SCC `restricted-v2`).
* `kubectl` (ou `oc`, no OpenShift) configurado para o cluster.

O container roda como não-root (`runAsNonRoot`, sem escalação de privilégio, sem capabilities, seccomp `RuntimeDefault`) e funciona com o UID aleatório que o OpenShift atribui. No OpenShift/OKD, `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions` são removidos automaticamente (ver `global.openshift.adaptSecurityContext`).

## Instalação

```bash
helm repo add <nome-do-repositorio> https://nds-cprm.github.io/helm-charts/
helm repo update
helm install my-nginx <nome-do-repositorio>/nginx
```

A partir de uma cópia deste repositório:

```bash
helm dependency build charts/nginx
helm install my-nginx charts/nginx
```

Para mudar a configuração, passe um arquivo de values com `-f` (vale também no `helm upgrade`):

```bash
helm upgrade --install my-nginx <nome-do-repositorio>/nginx -f my-values.yaml
```

Para testar a instalação (um pod faz uma requisição HTTP ao Service):

```bash
helm test my-nginx
```

Para desinstalar:

```bash
helm uninstall my-nginx
```

## Configuração

### Validação dos values

O chart traz um `values.schema.json`, que o Helm aplica no `install`, no `upgrade`, no `template` e no `lint`. Ele recusa, antes de criar qualquer recurso:

* a falta de `image.repository`, `containerPort` ou `service.port`, e tipos ou valores inválidos (por exemplo `service.type: Foo`, `extraEnv` como mapa em vez de lista, ou `image.tag: 1.30` sem aspas, que o YAML lê como o número `1.3`);
* securityContext que a SCC `restricted-v2` do OpenShift/OKD (e o Pod Security `restricted`) barraria, no pod, no container e nos `extraInitContainers`/`extraContainers`: `privileged: true`, `allowPrivilegeEscalation: true`, `runAsNonRoot: false`, `runAsUser: 0`, capabilities adicionadas além de `NET_BIND_SERVICE` e seccomp diferente de `RuntimeDefault` ou `Localhost`.

Chaves que o schema não conhece são aceitas.

```
Error: values don't meet the specifications of the schema(s) in the following chart(s):
nginx:
- securityContext.runAsUser: Must be greater than or equal to 1
```

Os parâmetros estão agrupados por assunto. A coluna "Exemplo" usa a forma compacta do YAML (`{chave: valor}` para mapas e `[...]` para listas), que pode ser escrita assim no arquivo de values ou expandida em várias linhas. Nas linhas que agrupam vários parâmetros, o exemplo mostra o nome do parâmetro usado. O `values.yaml` traz outros exemplos comentados.

### Globais

Valem para todas as imagens e todos os pods do chart, inclusive o do `helm test`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `global.openshift.adaptSecurityContext` | `auto`, `force` ou `disabled`. Em OpenShift/OKD, remove `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions`, que a SCC atribui. | `auto` | `force` |
| `global.imageRegistry` | Substitui o registry de todas as imagens do chart, inclusive o busybox do `helm test` (mirror, proxy cache, registry interno). Não altera `extraContainers`/`extraInitContainers`. | `""` | `harbor.example.org/dockerhub` |
| `global.imagePullSecrets` | Segredos de pull somados a `imagePullSecrets` (sem repetir), em todos os pods do chart, inclusive o do `helm test`. Nomes ou objetos `{name}`. | `[]` | `[mirror-cred]` |

### Imagem e nomes

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `image.repository` | O repositório da imagem Docker do Nginx. | `docker.io/nginx/nginx-unprivileged` | `harbor.example.org/nginx/nginx-unprivileged` |
| `image.pullPolicy` | A política de pull da imagem Docker (`IfNotPresent`, `Always`, `Never`). | `IfNotPresent` | `Always` |
| `image.tag` | Tag específica da imagem Docker do Nginx (deixa em branco para usar a tag padrão do chart). | `""` | `"1.30.9"` |
| `imagePullSecrets` | Lista de segredos para pull de imagens de um registro privado. | `[]` | `[{name: registry-cred}]` |
| `nameOverride` | Nome para sobrescrever o nome padrão do chart. | `""` | `web` |
| `fullnameOverride` | Nome completo para sobrescrever o nome gerado para os recursos. | `""` | `site-principal` |

### Pod e container

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `replicaCount` | Número desejado de réplicas do Nginx. | `1` | `3` |
| `containerPort` | Porta em que o nginx escuta no container (porta nomeada `http`). A imagem escuta na 8080; mude só se a configuração em `/etc/nginx/conf.d` usar outro `listen`. | `8080` | `8081` |
| `resources` | Requisições e limites de recursos para o pod do Nginx. | `{}` | `{requests: {cpu: 50m, memory: 64Mi}, limits: {memory: 128Mi}}` |
| `podAnnotations` | Anotações a serem adicionadas aos pods do Nginx (aceitam `tpl`). | `{}` | `{example.org/release: "{{ .Release.Name }}"}` |
| `podLabels` | Labels extras dos pods (aceitam `tpl`). Os pods já recebem `app.kubernetes.io/name`, `instance`, `version` e `managed-by`; chaves iguais a essas são ignoradas, para o Deployment continuar achando os pods. | `{}` | `{team: geo}` |
| `livenessProbe`, `readinessProbe` | Probes do container. Padrão: `httpGet` em `/` na porta `http`. Os campos informados substituem os do padrão; `httpGet` é combinado com o padrão (só `httpGet.path` mantém a porta); outro handler (`tcpSocket`, `exec`, `grpc`) substitui o padrão inteiro; `enabled: false` desliga. | `{}` | `readinessProbe: {httpGet: {path: /healthz}}` |
| `startupProbe` | Probe de inicialização. Sem padrão: só é criada se tiver um handler. | `{}` | `{tcpSocket: {port: http}, failureThreshold: 30}` |

### Segurança e ServiceAccount

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `podSecurityContext` | securityContext do pod. Combinado com os defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`. | `{}` | `{fsGroup: 101}` |
| `securityContext` | securityContext do container. Combinado com os defaults `allowPrivilegeEscalation: false` e `capabilities.drop: [ALL]`. Para o filesystem somente leitura, ver [o exemplo](#filesystem-somente-leitura). | `{}` | `{readOnlyRootFilesystem: true}` |
| `serviceAccount.create` | Indica se uma ServiceAccount deve ser criada. | `false` | `true` |
| `serviceAccount.name` | Nome da ServiceAccount a ser usada (se não criado automaticamente). | `""` | `nginx-web` |
| `serviceAccount.annotations` | Anotações a serem adicionadas à ServiceAccount. | `{}` | `{example.org/role: web}` |
| `automountServiceAccountToken` | Monta o token da ServiceAccount no pod. O nginx não chama a API do Kubernetes. | `false` | `true` |

### Service

Opções sem valor padrão (—) só aparecem no manifesto quando informadas, e só nos tipos de Service que as aceitam.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `service.type` | Tipo do serviço Kubernetes para expor o Nginx (`ClusterIP`, `LoadBalancer`, `NodePort`). | `ClusterIP` | `LoadBalancer` |
| `service.port` | Porta exposta pelo Service. Encaminha para a porta `http` do container, então pode ser `80` sem mudar a configuração do nginx. | `8080` | `80` |
| `service.sessionAffinity`, `service.sessionAffinityConfig` | Afinidade de sessão (`ClientIP`). | — | `sessionAffinity: ClientIP` |
| `service.externalTrafficPolicy` | `Cluster` ou `Local` (preserva o IP do cliente). Só em `NodePort`/`LoadBalancer`. | — | `Local` |
| `service.loadBalancerClass`, `service.loadBalancerSourceRanges`, `service.allocateLoadBalancerNodePorts`, `service.loadBalancerIP` | Opções de `LoadBalancer` (omitidas nos outros tipos). | — | `loadBalancerSourceRanges: [10.0.0.0/8]` |
| `service.clusterIP`, `service.internalTrafficPolicy`, `service.ipFamilyPolicy`, `service.ipFamilies` | Opções gerais do Service. | — | `ipFamilyPolicy: PreferDualStack` |

### Ingress

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `ingress.enabled` | Indica se um recurso Ingress deve ser criado para o Nginx. | `false` | `true` |
| `ingress.className` | Classe do Ingress a ser usada. | `""` | `nginx` |
| `ingress.annotations` | Anotações a serem adicionadas ao Ingress do Nginx. | `{}` | `{cert-manager.io/cluster-issuer: letsencrypt}` |
| `ingress.hosts` | Lista de hosts para o Ingress do Nginx. | `[{host: chart-example.local, paths: [{path: /, pathType: ImplementationSpecific}]}]` | `[{host: www.example.org, paths: [{path: /, pathType: Prefix}]}]` |
| `ingress.tls` | Configurações de TLS para o Ingress do Nginx. | `[]` | `[{secretName: www-tls, hosts: [www.example.org]}]` |

### Escala e disponibilidade

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `autoscaling.enabled` | Indica se o Horizontal Pod Autoscaler deve ser habilitado. | `false` | `true` |
| `autoscaling.minReplicas` | Número mínimo de réplicas para o autoscaling. | `1` | `2` |
| `autoscaling.maxReplicas` | Número máximo de réplicas para o autoscaling. | `5` | `10` |
| `autoscaling.targetCPUUtilizationPercentage` | Percentual alvo de utilização da CPU para o autoscaling. | `80` | `70` |
| `autoscaling.targetMemoryUtilizationPercentage` | Percentual alvo de utilização da memória para o autoscaling (opcional). | — | `80` |
| `pdb.enabled` | Cria um PodDisruptionBudget. | `false` | `true` |
| `pdb.minAvailable` / `pdb.maxUnavailable` | Informe só um (número ou porcentagem). Sem nenhum, usa `maxUnavailable: 1`. `minAvailable` >= `replicaCount` é recusado, porque bloquearia o drain de nós. | `""` | `maxUnavailable: 50%` |
| `pdb.unhealthyPodEvictionPolicy` | `IfHealthyBudget` ou `AlwaysAllow`. | — | `AlwaysAllow` |

### Agendamento

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `nodeSelector` | Seletor de nós para restringir em quais nós os pods podem ser agendados. | `{}` | `{kubernetes.io/os: linux}` |
| `tolerations` | Tolerâncias para permitir que os pods sejam agendados em nós com taints específicos. | `[]` | `[{key: dedicated, operator: Exists}]` |
| `affinity` | Regras de afinidade e anti-afinidade para controlar o agendamento de pods. | `{}` | `{nodeAffinity: {requiredDuringSchedulingIgnoredDuringExecution: …}}` |

### Extras do pod

Todos aceitam templates, por exemplo `name: "{{ .Release.Name }}-secrets"`.

| Parâmetro | Descrição | Padrão | Exemplo |
| :-- | :-- | :-- | :-- |
| `extraHosts` | Entradas extras no `/etc/hosts` do pod (`hostAliases`). | `[]` | `[{ip: 10.0.0.5, hostnames: [db.local]}]` |
| `extraEnv` | Variáveis de ambiente extras (lista de EnvVar; aceita `valueFrom` com `configMapKeyRef`/`secretKeyRef`). | `[]` | `[{name: TZ, value: America/Sao_Paulo}]` |
| `extraEnvFrom` | Carrega todas as chaves de ConfigMaps/Secrets como variáveis (`configMapRef`/`secretRef`, `prefix` opcional). | `[]` | `[{configMapRef: {name: nginx-env}}]` |
| `extraVolumes` | Volumes extras do pod (ex.: `configMap`, `secret`, `emptyDir`, `persistentVolumeClaim`). | `[]` | `[{name: html, configMap: {name: site-html}}]` |
| `extraVolumeMounts` | Pontos de montagem extras no container, para os volumes de `extraVolumes`. | `[]` | `[{name: html, mountPath: /usr/share/nginx/html}]` |
| `extraInitContainers` | Init containers extras. Cada item recebe os defaults de securityContext do container. Com `restartPolicy: Always`, vira sidecar nativo (Kubernetes ≥ 1.29). | `[]` | `[{name: init, image: docker.io/library/busybox:1.38, command: [true]}]` |
| `extraContainers` | Containers extras no pod (sidecars), com os mesmos defaults de securityContext. Imagens com USER root precisam de `securityContext.runAsUser` no item em Kubernetes puro. | `[]` | `[{name: exporter, image: docker.io/nginx/nginx-prometheus-exporter:1.4.2}]` |

Exemplo: variáveis e arquivos vindos de ConfigMap e Secret:

```yaml
extraEnv:
  - name: API_TOKEN
    valueFrom:
      secretKeyRef:
        name: api-credenciais
        key: token
extraEnvFrom:
  - configMapRef:
      name: nginx-env
extraVolumes:
  - name: certs
    secret:
      secretName: nginx-certs
extraVolumeMounts:
  - name: certs
    mountPath: /etc/nginx/certs
    readOnly: true
```

### Conteúdo e configuração do nginx

O chart não cria ConfigMaps. Para servir outro conteúdo ou trocar a configuração, monte um ConfigMap ou Secret com `extraVolumes` e `extraVolumeMounts`. Alterar o conteúdo desses ConfigMaps e Secrets não reinicia os pods: use `kubectl rollout restart deployment/<release>-nginx` ou mude uma anotação em `podAnnotations`.

| Caminho | Conteúdo |
| :------ | :------- |
| `/usr/share/nginx/html` | arquivos servidos |
| `/etc/nginx/conf.d` | configuração do servidor (`default.conf`); o `listen` deve ser a porta de `containerPort` (8080) |

```yaml
extraVolumes:
  - name: html
    configMap:
      name: "{{ .Release.Name }}-html"
  - name: conf
    configMap:
      name: meu-nginx-conf
extraVolumeMounts:
  - name: html
    mountPath: /usr/share/nginx/html
    readOnly: true
  - name: conf
    mountPath: /etc/nginx/conf.d
    readOnly: true
```

### Filesystem somente leitura

O nginx pode rodar com o filesystem da imagem somente leitura. Ele só grava em `/tmp` (o pid e os temporários `client_temp`, `proxy_temp` etc.); os logs já vão para stdout e stderr. Monte um `emptyDir` em `/tmp`:

```yaml
# readonly-values.yaml
securityContext:
  readOnlyRootFilesystem: true
extraVolumes:
  - name: tmp
    emptyDir: {}          # aceita sizeLimit (ex.: 256Mi) ou medium: Memory
extraVolumeMounts:
  - name: tmp
    mountPath: /tmp
```

```bash
helm install my-nginx <nome-do-repositorio>/nginx -f readonly-values.yaml
```

Para servir conteúdo próprio, acrescente os volumes do html e da configuração (ver acima) às mesmas listas. O Helm substitui listas inteiras: se outro arquivo de values também definir `extraVolumes` ou `extraVolumeMounts`, ele precisa repetir o item `tmp`. Sem ele, o pod não sobe (`mkdir() "/tmp/proxy_temp" failed (30: Read-only file system)`).

Os scripts do entrypoint da imagem que alteram arquivos em `/etc/nginx` não fazem efeito com o filesystem somente leitura: o `listen` IPv6 não é adicionado ao `default.conf`, e um modelo em `/etc/nginx/templates` não é processado (ver abaixo).

### Modelos com variáveis de ambiente (envsubst)

O entrypoint da imagem gera a configuração a partir de `/etc/nginx/templates/*.template`, substituindo as variáveis de ambiente, e grava o resultado em `/etc/nginx/conf.d`. Com o filesystem somente leitura, o script não tem onde gravar: o erro aparece só no log, e o nginx sobe com a página padrão. Nesse caso, monte também um `emptyDir` em `/etc/nginx/conf.d`:

```yaml
securityContext:
  readOnlyRootFilesystem: true
extraEnv:
  - name: BACKEND_HOST
    value: api.example.org
extraVolumes:
  - name: tmp
    emptyDir: {}
  - name: templates
    configMap:
      name: meu-nginx-templates   # chave default.conf.template
  - name: confd
    emptyDir: {}
extraVolumeMounts:
  - name: tmp
    mountPath: /tmp
  - name: templates
    mountPath: /etc/nginx/templates
    readOnly: true
  - name: confd
    mountPath: /etc/nginx/conf.d
```

O `emptyDir` esconde o `default.conf` da imagem, então o modelo precisa trazer o bloco `server` completo, com `listen` na porta de `containerPort`.

> **Mudança incompatível na 1.0.0:** os values `overrides.html` e `overrides.default` foram removidos. Para migrar, troque cada `overrides.<x>` (`type`/`name`) pelo volume e pela montagem equivalentes acima. Com `type: secret`, o volume usa `secret.secretName`.

## Acesso

Dentro do cluster, o nginx responde no Service `<release>-nginx`, na porta de `service.port` (padrão `8080`). Com o Ingress habilitado, use os hosts de `ingress.hosts`. As instruções exatas aparecem no fim do `helm install` (e em `helm get notes <release>`).

## Contribuições

Abra uma issue ou um pull request em <https://github.com/nds-cprm/helm-charts>.
