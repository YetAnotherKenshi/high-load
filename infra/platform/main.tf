variable "env" { type = string }
variable "kubeconfig" { type = string }
variable "contexts" { type = map(string) }
variable "monitoring" { type = string }

provider "helm" {
  alias = "europe-west1"
  kubernetes {
    config_path    = pathexpand(var.kubeconfig)
    config_context = lookup(var.contexts, "europe-west1", null)
  }
}

module "europe-west1" {
  count      = contains(keys(var.contexts), "europe-west1") ? 1 : 0
  source     = "./cluster"
  providers  = { helm = helm.europe-west1 }
  env        = var.env
  monitoring = var.monitoring
}

provider "helm" {
  alias = "europe-west4"
  kubernetes {
    config_path    = pathexpand(var.kubeconfig)
    config_context = lookup(var.contexts, "europe-west4", null)
  }
}

module "europe-west4" {
  count      = contains(keys(var.contexts), "europe-west4") ? 1 : 0
  source     = "./cluster"
  providers  = { helm = helm.europe-west4 }
  env        = var.env
  monitoring = var.monitoring
}

provider "helm" {
  alias = "us-east1"
  kubernetes {
    config_path    = pathexpand(var.kubeconfig)
    config_context = lookup(var.contexts, "us-east1", null)
  }
}

module "us-east1" {
  count      = contains(keys(var.contexts), "us-east1") ? 1 : 0
  source     = "./cluster"
  providers  = { helm = helm.us-east1 }
  env        = var.env
  monitoring = var.monitoring
}

provider "helm" {
  alias = "us-east4"
  kubernetes {
    config_path    = pathexpand(var.kubeconfig)
    config_context = lookup(var.contexts, "us-east4", null)
  }
}

module "us-east4" {
  count      = contains(keys(var.contexts), "us-east4") ? 1 : 0
  source     = "./cluster"
  providers  = { helm = helm.us-east4 }
  env        = var.env
  monitoring = var.monitoring
}

provider "helm" {
  alias = "asia-northeast1"
  kubernetes {
    config_path    = pathexpand(var.kubeconfig)
    config_context = lookup(var.contexts, "asia-northeast1", null)
  }
}

module "asia-northeast1" {
  count      = contains(keys(var.contexts), "asia-northeast1") ? 1 : 0
  source     = "./cluster"
  providers  = { helm = helm.asia-northeast1 }
  env        = var.env
  monitoring = var.monitoring
}

provider "helm" {
  alias = "asia-northeast2"
  kubernetes {
    config_path    = pathexpand(var.kubeconfig)
    config_context = lookup(var.contexts, "asia-northeast2", null)
  }
}

module "asia-northeast2" {
  count      = contains(keys(var.contexts), "asia-northeast2") ? 1 : 0
  source     = "./cluster"
  providers  = { helm = helm.asia-northeast2 }
  env        = var.env
  monitoring = var.monitoring
}
