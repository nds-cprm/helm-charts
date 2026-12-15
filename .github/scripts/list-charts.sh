#!/usr/bin/env bash
# Lista diretórios de charts (um por linha), respeitando excluded-charts do ct.yaml.
#
# Uso: list-charts.sh <modo>
#   all                todos os charts
#   unpublished        só os charts cuja versão ainda não tem a tag
#                      <nome>-<versão> (o que o chart-releaser vai publicar).
#                      Precisa das tags no checkout (fetch-depth: 0).
#   common-dependents  só os charts que dependem da common local
#                      (repository: file://../common)
set -euo pipefail

mode="${1:?informe o modo: all, unpublished ou common-dependents}"
root="$(git rev-parse --show-toplevel)"
cd "$root"

# excluded-charts do ct.yaml (itens "  - nome", com ou sem comentário)
excluded=$(awk '
  /^excluded-charts:/ {on=1; next}
  on && /^[^[:space:]-]/ {on=0}
  on && /^[[:space:]]*-[[:space:]]*/ {sub(/^[[:space:]]*-[[:space:]]*/, ""); sub(/[[:space:]]*#.*/, ""); print}
' ct.yaml)

field() { # <campo> <Chart.yaml>
  sed -n "s/^$1:[[:space:]]*//p" "$2" | head -1 | tr -d '"'"'"
}

for dir in charts/*/; do
  dir="${dir%/}"
  name="$(basename "$dir")"
  [ -f "$dir/Chart.yaml" ] || continue
  if grep -qx "$name" <<< "$excluded"; then continue; fi
  case "$mode" in
    all) echo "$dir" ;;
    unpublished)
      tag="$(field name "$dir/Chart.yaml")-$(field version "$dir/Chart.yaml")"
      git rev-parse -q --verify "refs/tags/$tag" >/dev/null || echo "$dir"
      ;;
    common-dependents)
      if grep -q 'file://\.\./common' "$dir/Chart.yaml"; then echo "$dir"; fi
      ;;
    *) echo "modo inválido: $mode (use all, unpublished ou common-dependents)" >&2; exit 2 ;;
  esac
done
