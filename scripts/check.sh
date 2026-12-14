#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
k8s=1.35.0
istio=oci://gcr.io/istio-release/charts
version=1.30.2
crds=https://raw.githubusercontent.com/datreeio/CRDs-catalog/main
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

terraform fmt -check -recursive infra
for dir in infra/terraform infra/platform; do
  terraform -chdir="$dir" init -backend=false
  terraform -chdir="$dir" validate
  for env in dev prod; do
    terraform -chdir="$dir" test -var-file="envs/$env.tfvars"
  done
done
helm dependency build deploy
helm template istio-base "$istio/base" --version "$version" --namespace istio-system > "$tmp/base"
grep -q '^kind: CustomResourceDefinition$' "$tmp/base"
for env in dev prod; do
  echo "Checking $env"
  values="deploy/values-$env.yaml"
  helm lint deploy -f "$values"
  helm template taxi deploy -f "$values" --namespace taxi --kube-version "$k8s" |
    kubeconform -strict -summary -kubernetes-version "$k8s" -schema-location default \
      -schema-location "$crds/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json"

  helm template istiod "$istio/istiod" --version "$version" --namespace istio-system \
    -f "infra/platform/istiod-$env.yaml" > "$tmp/istiod"
  helm template ingress "$istio/gateway" --version "$version" --namespace istio-ingress \
    -f "infra/platform/gateway-$env.yaml" > "$tmp/gateway"
  grep -q '^kind: Deployment$' "$tmp/istiod"
  grep -q '^  type: LoadBalancer$' "$tmp/gateway"

  helm template monitoring kube-prometheus-stack --repo https://prometheus-community.github.io/helm-charts \
    --version 77.12.0 --namespace monitoring --include-crds --kube-version "$k8s" \
    -f "infra/platform/monitoring-values-$env.yaml" > "$tmp/monitoring"
  for crd in prometheuses servicemonitors podmonitors prometheusrules; do
    grep -q "^  name: $crd.monitoring.coreos.com$" "$tmp/monitoring"
  done
  grep -q '^kind: Deployment$' "$tmp/monitoring"
  grep -q 'image: .*prometheus-operator/prometheus-operator:' "$tmp/monitoring"
  grep -q '^kind: Prometheus$' "$tmp/monitoring"
done
