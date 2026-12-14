mock_provider "helm" { alias = "europe-west1" }
mock_provider "helm" { alias = "europe-west4" }
mock_provider "helm" { alias = "us-east1" }
mock_provider "helm" { alias = "us-east4" }
mock_provider "helm" { alias = "asia-northeast1" }
mock_provider "helm" { alias = "asia-northeast2" }

run "sites" {
  command = plan
  assert {
    condition = (
      length(var.contexts) == (var.env == "prod" ? 6 : 1) &&
      var.monitoring == "monitoring-values-${var.env}.yaml" &&
      fileexists(var.monitoring)
    )
    error_message = "Check contexts and monitoring values."
  }
}
