terraform {
  required_version = ">= 1.10"
  backend "gcs" {}
  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "2.17.0"
    }
  }
}
