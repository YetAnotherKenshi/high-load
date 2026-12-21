#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
k8s=1.35.0
version=1.30.2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

dirs=(infra/platform)
if [[ ${1:-} != --operations ]]; then
  dirs+=(infra/terraform)
fi
terraform fmt -check -recursive infra
for dir in "${dirs[@]}"; do
  terraform -chdir="$dir" init -backend=false -lockfile=readonly
  terraform -chdir="$dir" validate
  for env in dev prod; do
    terraform -chdir="$dir" test -var-file="envs/$env.tfvars"
  done
done

istio=https://blob.istio.io/istio-release/charts
for chart in base istiod gateway; do
  curl -fsSL --retry 3 "$istio/$chart-$version.tgz" -o "$tmp/$chart.tgz"
  helm show chart "$tmp/$chart.tgz" | grep -Fx "version: $version"
done
stack="$tmp/kube-prometheus-stack-77.12.0.tgz"
curl -fsSL --retry 3 "https://github.com/prometheus-community/helm-charts/releases/download/kube-prometheus-stack-77.12.0/kube-prometheus-stack-77.12.0.tgz" -o "$stack"
for kind in application appproject; do
  curl -fsSL "https://raw.githubusercontent.com/argoproj/argo-cd/v3.2.0/manifests/crds/$kind-crd.yaml" -o "$tmp/$kind.yaml"
done
curl -fsSL "https://raw.githubusercontent.com/kubernetes/kubernetes/v$k8s/api/openapi-spec/v3/apis__apiextensions.k8s.io__v1_openapi.json" -o "$tmp/extensions.json"

validate() {
  kubeconform -cache "$tmp" -strict -summary -kubernetes-version "$k8s" \
    -schema-location "$tmp/{{.Group}}_{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
    -schema-location default "$@"
}

render() {
  local name=$1 chart=$2 namespace=$3
  shift 3
  helm lint "$chart" --kube-version "$k8s" --namespace "$namespace" "$@"
  helm template "$name" "$chart" --namespace "$namespace" --kube-version "$k8s" \
    --include-crds "$@" > "$tmp/$name.yaml"
}

helm dependency build deploy
for env in dev prod; do
  echo "Checking $env"
  render istio-base "$tmp/base.tgz" istio-system
  grep -q '^kind: CustomResourceDefinition$' "$tmp/istio-base.yaml"
  render taxi deploy taxi -f "deploy/values-$env.yaml"
  render istiod "$tmp/istiod.tgz" istio-system -f "infra/platform/istiod-$env.yaml"
  render ingress "$tmp/gateway.tgz" istio-ingress -f "infra/platform/gateway-$env.yaml"
  render monitoring "$stack" monitoring -f "infra/platform/monitoring-values-$env.yaml"
  grep -q '^kind: Deployment$' "$tmp/istiod.yaml"
  grep -q '^  type: LoadBalancer$' "$tmp/ingress.yaml"
  grep -q 'name: http-envoy-prom' "$tmp/ingress.yaml"
  for crd in prometheuses servicemonitors podmonitors prometheusrules; do
    grep -q "^  name: $crd.monitoring.coreos.com$" "$tmp/monitoring.yaml"
  done
  grep -q '^kind: Deployment$' "$tmp/monitoring.yaml"
  grep -q 'image: .*prometheus-operator/prometheus-operator:' "$tmp/monitoring.yaml"
  grep -q '^kind: Prometheus$' "$tmp/monitoring.yaml"
  ruby scripts/schemas.rb "$tmp" "$tmp"/{istio-base,monitoring,application,appproject}.yaml
  istioctl validate -f "$tmp/taxi.yaml" -f monitoring/telemetry/ingress.yaml
  istioctl analyze --use-kube=false -n taxi "$tmp/taxi.yaml" "$tmp/ingress.yaml" monitoring/telemetry/ingress.yaml
  validate "$tmp/taxi.yaml"
  validate "$tmp"/{istio-base,istiod,ingress,monitoring}.yaml

  ruby -ryaml -e '
    groups = File.read(ARGV[0]).split(/^---[ \t]*$/).grep(/^kind: PrometheusRule$/).flat_map do |part|
      YAML.safe_load(part, permitted_classes: [Symbol]).fetch("spec").fetch("groups")
    end
    puts({"groups" => groups}.to_yaml)
  ' "$tmp/monitoring.yaml" > "$tmp/platform-rules.yaml"
  promtool check rules --lint=none "$tmp/platform-rules.yaml"
done
validate deploy/argocd monitoring
mkdir "$tmp/rules"
for file in monitoring/rules/*.yaml; do
  rules="$tmp/rules/${file##*/}"
  ruby -ryaml -e 'puts YAML.safe_load(File.read(ARGV[0])).fetch("spec").to_yaml' "$file" > "$rules"
  promtool check rules --lint-fatal "$rules"
done
cp scripts/orders.test.yaml "$tmp/rules/"
promtool test rules "$tmp/rules/orders.test.yaml"
