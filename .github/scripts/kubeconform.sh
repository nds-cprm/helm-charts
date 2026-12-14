#!/usr/bin/env bash
# Renderiza cada chart (values padrão + charts/<chart>/ci/*-values.yaml) e valida
# os manifestos contra os schemas da versão de Kubernetes informada.
# Uso: kubeconform.sh <kube-version> <chart-dir>...
set -euo pipefail

KUBE_VERSION="${1:?informe a versão do Kubernetes, ex.: 1.31.0}"
shift

status=0
for chart in "$@"; do
  grep -qE '^type:[[:space:]]*library' "$chart/Chart.yaml" && continue
  helm dependency build "$chart" >/dev/null

  values_files=("")
  for f in "$chart"/ci/*-values.yaml; do
    [ -e "$f" ] && values_files+=("$f")
  done

  for vf in "${values_files[@]}"; do
    echo "==> $chart ${vf:+(com $vf)}"
    if ! helm template ci-test "$chart" --kube-version "$KUBE_VERSION" ${vf:+-f "$vf"} \
        | kubeconform -strict -summary -kubernetes-version "$KUBE_VERSION" \
            -schema-location default \
            -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'; then
      status=1
    fi
  done
done
exit $status
