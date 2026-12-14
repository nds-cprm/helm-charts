#!/usr/bin/env bash
# Renderiza um chart em vários cenários e grava um arquivo por cenário.
# Usado para comparar a saída antes/depois de refatorações (ver compare-renders.py).
#
# Uso: render-scenarios.sh <chart-dir> <out-dir> [kube-version]
#
# Cenários: default, cada charts/<chart>/ci/*-values.yaml, nameOverride,
# fullnameOverride e ServiceAccount existente.
set -euo pipefail

chart="${1:?informe o diretório do chart}"
out="${2:?informe o diretório de saída}"
kube="${3:-1.29.0}"
mkdir -p "$out"

if grep -q '^dependencies:' "$chart/Chart.yaml"; then
  helm dependency build --skip-refresh "$chart" >/dev/null
fi

render() { # <nome> <release> [args...]
  local name=$1 release=$2; shift 2
  # namespace fixo: sem ele o helm usa o do kubeconfig atual e a saída varia entre máquinas
  helm template "$release" "$chart" --namespace render-test --kube-version "$kube" "$@" > "$out/$name.yaml"
}

render default rel
for f in "$chart"/ci/*-values.yaml; do
  [ -e "$f" ] || continue
  render "ci-$(basename "$f" -values.yaml)" rel -f "$f"
done
render nameoverride my-release-x --set nameOverride=web
render fullnameoverride rel --set fullnameOverride=custom-fn
render sa-existing rel --set serviceAccount.create=false --set serviceAccount.name=existing

ls "$out"
