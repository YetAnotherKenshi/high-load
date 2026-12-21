terraform {
  required_providers {
    helm = { source = "hashicorp/helm" }
  }
}

variable "env" { type = string }
variable "monitoring" { type = string }

locals {
  istio   = "https://blob.istio.io/istio-release/charts"
  version = "1.30.2"
}

resource "helm_release" "base" {
  name             = "istio-base"
  repository       = local.istio
  chart            = "base"
  version          = local.version
  namespace        = "istio-system"
  create_namespace = true
}

resource "helm_release" "istiod" {
  name             = "istiod"
  repository       = local.istio
  chart            = "istiod"
  version          = local.version
  namespace        = "istio-system"
  create_namespace = true
  values           = [file("${path.root}/istiod-${var.env}.yaml")]
  depends_on       = [helm_release.base]
}

resource "helm_release" "gateway" {
  name             = "ingress"
  repository       = local.istio
  chart            = "gateway"
  version          = local.version
  namespace        = "istio-ingress"
  create_namespace = true
  values           = [file("${path.root}/gateway-${var.env}.yaml")]
  timeout          = 900
  depends_on       = [helm_release.istiod]
}

resource "helm_release" "monitoring" {
  name             = "monitoring"
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "kube-prometheus-stack"
  version          = "77.12.0"
  namespace        = "monitoring"
  create_namespace = true
  values           = [file("${path.root}/${var.monitoring}")]
  timeout          = 900
}
