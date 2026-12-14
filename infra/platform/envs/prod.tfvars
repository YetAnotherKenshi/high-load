env        = "prod"
kubeconfig = "~/.kube/config"
monitoring = "monitoring-values-prod.yaml"
contexts = {
  europe-west1    = "gke_kenshi-taxi-prod_europe-west1_taxi-prod"
  europe-west4    = "gke_kenshi-taxi-prod_europe-west4_taxi-prod"
  us-east1        = "gke_kenshi-taxi-prod_us-east1_taxi-prod"
  us-east4        = "gke_kenshi-taxi-prod_us-east4_taxi-prod"
  asia-northeast1 = "gke_kenshi-taxi-prod_asia-northeast1_taxi-prod"
  asia-northeast2 = "gke_kenshi-taxi-prod_asia-northeast2_taxi-prod"
}
