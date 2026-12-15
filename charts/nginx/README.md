# Chart Helm do Nginx

![Imagem do nginx](https://nginx.org/nginx.png)

Este Chart Helm implanta o Nginx no Kubernetes.

## Pré-requisitos

* Helm instalado (versão 3 ou superior recomendada)
* Kubernetes cluster em execução (testado em OpenShift local e OCP)
* `kubectl` configurado para interagir com o seu cluster (`oc`, no caso de OpenShift)

## Instalando o Chart

Para instalar o chart com um nome de release de `my-nginx`:

```bash
helm install my-nginx .
```

Ou, se o chart estiver em um repositório Helm:

```bash
helm repo add <nome-do-repositorio> https://nds-cprm.github.io/helm-charts/
helm repo update
helm install my-nginx <nome-do-repositorio>/nginx
```

## Desinstalando o Chart

Para desinstalar a release `my-nginx`:

```bash
helm uninstall my-nginx
```

# Configuração

A tabela abaixo lista os parâmetros configuráveis do chart Nginx e seus valores padrão. Você pode sobrescrever esses valores durante a instalação ou em um arquivo `values.yaml` personalizado.

### Parâmetros gerais

| Parâmetro                     | Descrição                                                                  | Valor Padrão           |
| :---------------------------- | :------------------------------------------------------------------------- | :--------------------- |
| `replicaCount`                | Número desejado de réplicas do Nginx.                                      | `1`                    |
| `image.repository`            | O repositório da imagem Docker do Nginx.                                   | `docker.io/nginx/nginx-unprivileged` |
| `image.pullPolicy`            | A política de pull da imagem Docker (`IfNotPresent`, `Always`, `Never`).    | `IfNotPresent`         |
| `image.tag`                   | Tag específica da imagem Docker do Nginx (deixa em branco para usar a tag padrão do chart). | `""`                   |
| `imagePullSecrets`            | Lista de segredos para pull de imagens de um registro privado.             | `[]`                   |
| `nameOverride`                | Nome para sobrescrever o nome padrão do chart.                             | `""`                   |
| `fullnameOverride`            | Nome completo para sobrescrever o nome gerado para os recursos.           | `""`                   |
| `serviceAccount.create`       | Indica se uma ServiceAccount deve ser criada.                             | `false`                |
| `serviceAccount.annotations`  | Anotações a serem adicionadas à ServiceAccount.                           | `{}`                   |
| `serviceAccount.name`         | Nome da ServiceAccount a ser usada (se não criado automaticamente).         | `""`                   |
| `automountServiceAccountToken` | Monta o token da ServiceAccount no pod. O nginx não chama a API do Kubernetes. | `false` |
| `podAnnotations`              | Anotações a serem adicionadas aos pods do Nginx (aceitam `tpl`, ex.: `"{{ .Release.Name }}"`).                           | `{}`                   |
| `podLabels`                   | Labels extras dos pods (aceitam `tpl`). Chaves iguais às de seleção (`app.kubernetes.io/name` e `instance`) são ignoradas, para o Deployment continuar achando os pods. | `{}` |
| `podSecurityContext`          | securityContext do pod. Combinado com os defaults `runAsNonRoot: true`, `seccompProfile: RuntimeDefault` e `fsGroupChangePolicy: OnRootMismatch`. | `{}` |
| `securityContext`             | securityContext do container. Combinado com os defaults `allowPrivilegeEscalation: false` e `capabilities.drop: [ALL]`. Para o filesystem somente leitura, ver [o exemplo](#filesystem-somente-leitura). | `{}` |
| `global.openshift.adaptSecurityContext` | `auto`, `force` ou `disabled`. Em OpenShift/OKD, remove `runAsUser`, `runAsGroup`, `fsGroup` e `seLinuxOptions`, que a SCC atribui. | `auto` |
| `global.imageRegistry` | Substitui o registry de todas as imagens do chart, inclusive o busybox do `helm test` (mirror, proxy cache, registry interno). Não altera `extraContainers`/`extraInitContainers`. | `""` |
| `global.imagePullSecrets` | Segredos de pull somados a `imagePullSecrets` (sem repetir), em todos os pods do chart, inclusive o do `helm test`. Nomes ou objetos `{name}`. | `[]` |
| `service.type`                | Tipo do serviço Kubernetes para expor o Nginx (`ClusterIP`, `LoadBalancer`, `NodePort`). | `ClusterIP`            |
| `containerPort`               | Porta em que o nginx escuta no container (porta nomeada `http`). A imagem escuta na 8080; mude só se a configuração em `/etc/nginx/conf.d` usar outro `listen`. | `8080` |
| `service.port`                | Porta exposta pelo Service. Encaminha para a porta `http` do container, então pode ser `80` sem mudar a configuração do nginx. | `8080` |
| `service.sessionAffinity`, `service.sessionAffinityConfig` | Afinidade de sessão (`ClientIP`). | — |
| `service.externalTrafficPolicy` | `Cluster` ou `Local` (preserva o IP do cliente). Só em `NodePort`/`LoadBalancer`. | — |
| `service.loadBalancerClass`, `service.loadBalancerSourceRanges`, `service.allocateLoadBalancerNodePorts`, `service.loadBalancerIP` | Opções de `LoadBalancer` (omitidas nos outros tipos). | — |
| `service.clusterIP`, `service.internalTrafficPolicy`, `service.ipFamilyPolicy`, `service.ipFamilies` | Opções gerais do Service. | — |
| `livenessProbe`, `readinessProbe` | Probes do container. Padrão: `httpGet` em `/` na porta `http`. Os campos informados substituem os do padrão; `httpGet` é combinado com o padrão (só `httpGet.path` mantém a porta); outro handler (`tcpSocket`, `exec`, `grpc`) substitui o padrão inteiro; `enabled: false` desliga. | `{}` |
| `startupProbe`                | Probe de inicialização. Sem padrão: só é criada se tiver um handler.       | `{}`                   |
| `ingress.enabled`             | Indica se um recurso Ingress deve ser criado para o Nginx.                 | `false`                |
| `ingress.className`           | Classe do Ingress a ser usada.                                            | `""`                   |
| `ingress.annotations`         | Anotações a serem adicionadas ao Ingress do Nginx.                         | `{}`                   |
| `ingress.hosts`               | Lista de hosts para o Ingress do Nginx.                                    | `- host: nginx-unprivileged.apps-crc.testing...` |
| `ingress.tls`                 | Configurações de TLS para o Ingress do Nginx.                           | `[]`                   |
| `resources`                   | Requisições e limites de recursos para o pod do Nginx.                     | `{}`                   |
| `autoscaling.enabled`         | Indica se o Horizontal Pod Autoscaler deve ser habilitado.               | `false`                |
| `autoscaling.minReplicas`     | Número mínimo de réplicas para o autoscaling.                              | `1`                    |
| `autoscaling.maxReplicas`     | Número máximo de réplicas para o autoscaling.                              | `5`                    |
| `autoscaling.targetCPUUtilizationPercentage` | Percentual alvo de utilização da CPU para o autoscaling.                  | `80`                   |
| `pdb.enabled`                 | Cria um PodDisruptionBudget.                                              | `false`                |
| `pdb.minAvailable` / `pdb.maxUnavailable` | Informe só um (número ou porcentagem). Sem nenhum, usa `maxUnavailable: 1`. `minAvailable` >= `replicaCount` é recusado, porque bloquearia o drain de nós. | `""` |
| `pdb.unhealthyPodEvictionPolicy` | `IfHealthyBudget` ou `AlwaysAllow`.                                    | —                      |
| `nodeSelector`                | Seletor de nós para restringir em quais nós os pods podem ser agendados.   | `{}`                   |
| `tolerations`                 | Tolerâncias para permitir que os pods sejam agendados em nós com taints específicos. | `[]`                   |
| `affinity`                    | Regras de afinidade e anti-afinidade para controlar o agendamento de pods. | `{}`                   |
| `extraHosts`                  | Entradas extras no `/etc/hosts` do pod (`hostAliases`).                   | `[]`                   |
| `extraEnv`                    | Variáveis de ambiente extras (lista de EnvVar; aceita `valueFrom` com `configMapKeyRef`/`secretKeyRef`). | `[]` |
| `extraEnvFrom`                | Carrega todas as chaves de ConfigMaps/Secrets como variáveis (`configMapRef`/`secretRef`, `prefix` opcional). | `[]` |
| `extraVolumes`                | Volumes extras do pod (ex.: `configMap`, `secret`, `emptyDir`, `persistentVolumeClaim`). | `[]` |
| `extraVolumeMounts`           | Pontos de montagem extras no container, para os volumes de `extraVolumes`. | `[]` |
| `extraInitContainers`         | Init containers extras. Cada item recebe os defaults de securityContext do container. Com `restartPolicy: Always`, vira sidecar nativo (Kubernetes ≥ 1.29). | `[]` |
| `extraContainers`             | Containers extras no pod (sidecars), com os mesmos defaults de securityContext. Imagens com USER root precisam de `securityContext.runAsUser` no item em Kubernetes puro. | `[]` |

Todos os parâmetros `extra*` aceitam templates, por exemplo `name: "{{ .Release.Name }}-secrets"`.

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

O chart não cria ConfigMaps. Para servir outro conteúdo ou trocar a configuração, monte um ConfigMap ou Secret com `extraVolumes` e `extraVolumeMounts`:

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

## Uso

> Os ConfigMaps e Secrets montados por `extraVolumes` não são acompanhados: alterar o conteúdo deles não reinicia os pods. Use `kubectl rollout restart deployment/<release>-nginx` ou mude uma anotação em `podAnnotations`.

Após a instalação, você pode acessar o Nginx através do serviço Kubernetes exposto na porta de `service.port` (padrão `8080`) dentro do cluster. Se o Ingress estiver habilitado e configurado, você poderá acessar o Nginx através do hostname definido em `ingress.hosts`.

## Configuração Avançada

Você pode personalizar ainda mais a implantação do Nginx criando um arquivo `values.yaml` personalizado e fornecendo-o durante a instalação ou atualização do chart:

```bash
helm install -f my-values.yaml my-nginx .
# ou
helm upgrade -f my-values.yaml my-nginx .
```

Consulte o arquivo `values.yaml` para obter todos os parâmetros configuráveis.

## Contribuições

Sinta-se à vontade para contribuir com este chart através de pull requests no repositório.