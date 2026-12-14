#!/usr/bin/env bash
# Teste da biblioteca charts/common por saída de referência.
#
# Renderiza o chart de teste (fixture/) com cada cenário de scenarios/ e compara
# com golden/:
#   - <cenário>.yaml       -> golden/<cenário>.yaml (manifestos, sem "# Source:")
#   - fail-<cenário>.yaml  -> golden/fail-<cenário>.txt (mensagem de erro esperada)
# Uma linha "# helm-args: ..." no cenário acrescenta argumentos ao helm template.
#
# Uso:
#   tests/common/run.sh            compara; sai com 1 se algo diferir
#   tests/common/run.sh --update   regrava golden/ (revise o diff antes de commitar!)
set -euo pipefail

dir="$(cd "$(dirname "$0")" && pwd)"
chart="$dir/fixture"
update=false
[ "${1:-}" = "--update" ] && update=true

helm dependency build --skip-refresh "$chart" >/dev/null

render() { # <cenário> [args extras...]
  local scenario=$1; shift
  # namespace e versão fixos: a saída não pode depender do kubeconfig local
  helm template ci "$chart" --namespace common-test --kube-version 1.29.0 -f "$scenario" "$@"
}

status=0
for scenario in "$dir"/scenarios/*.yaml; do
  name="$(basename "$scenario" .yaml)"
  read -r -a args <<< "$(sed -n 's/^# helm-args: //p' "$scenario")"

  if [[ $name == fail-* ]]; then
    golden="$dir/golden/$name.txt"
    if out="$(render "$scenario" "${args[@]}" 2>&1)"; then
      actual="ERRO ESPERADO NÃO OCORREU"
    else
      # só a mensagem do fail, sem o caminho do template
      actual="$(grep -oE 'execution error at \([^)]*\): .*' <<< "$out" | sed -E 's/^execution error at \([^)]*\): //')"
    fi
  else
    golden="$dir/golden/$name.yaml"
    actual="$(render "$scenario" "${args[@]}" | grep -v '^# Source: ')"
  fi

  if $update; then
    printf '%s\n' "$actual" > "$golden"
    echo "atualizado: golden/$(basename "$golden")"
  elif diff -u --label "golden/$(basename "$golden")" --label "atual" "$golden" <(printf '%s\n' "$actual"); then
    echo "ok: $name"
  else
    echo "FALHOU: $name" >&2
    status=1
  fi
done

if ! $update; then
  [ $status -eq 0 ] && echo "common: todos os cenários conferem com golden/" \
    || echo "common: há diferenças. Se forem intencionais, rode com --update e revise o diff." >&2
fi
exit $status
