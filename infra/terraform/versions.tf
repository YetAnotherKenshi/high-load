terraform {
  required_version = ">= 1.10"
  backend "gcs" {}
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "6.49.2"
    }
  }
}
