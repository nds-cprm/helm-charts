# Teste da biblioteca `common`

A `common` é um chart de biblioteca, então não renderiza sozinha. O teste usa o chart `fixture/`, que chama todos os helpers da biblioteca com contexto raiz e com componente em dict. Ele renderiza esse chart com cada cenário de `scenarios/` e compara o resultado, como texto exato, com a saída de referência em `golden/`.

```bash
tests/common/run.sh            # compara e valida; sai com 1 se algo falhar
tests/common/run.sh --update   # regrava golden/ depois de uma mudança intencional (e valida)
```

Depois da comparação, os manifestos de `golden/` são validados com o [kubeconform](https://github.com/yannh/kubeconform) em modo estrito, contra os schemas do Kubernetes 1.29 e 1.31 (variável `KUBE_VERSIONS`). A comparação de texto aceitaria um manifesto inválido, por exemplo `port:` vazio ou um campo inexistente. A validação recusa. Sem o kubeconform no PATH, a validação é pulada com um aviso. No CI, `REQUIRE_KUBECONFORM=1` transforma a ausência em erro.

- **`scenarios/<nome>.yaml`:** values do cenário. A referência fica em `golden/<nome>.yaml`, com os manifestos renderizados sem os comentários `# Source:`.
- **`scenarios/fail-<nome>.yaml`:** cenário que precisa falhar. A referência fica em `golden/fail-<nome>.txt`, com a mensagem de erro esperada.
- **`# helm-args: ...`:** uma linha assim no cenário acrescenta argumentos ao `helm template`. Por exemplo, `--api-versions security.openshift.io/v1` simula um cluster OpenShift.

A renderização usa namespace e versão de Kubernetes fixos, então não depende do kubeconfig local. O CI (`.github/workflows/lint-test.yml`) roda o teste com o Helm na mesma versão usada para gerar o golden.

## Ao mudar a `common`

1. **Helper novo:** use-o em `fixture/templates/`. Se ele tiver parâmetros ou modos novos, crie um cenário em `scenarios/`.
2. **Comparação:** rode `run.sh`. Se só o que você mudou intencionalmente aparecer no diff, rode `run.sh --update`.
3. **Revisão:** revise o diff de `golden/` no commit. Ele mostra exatamente o que muda para todos os charts que usam a biblioteca.
