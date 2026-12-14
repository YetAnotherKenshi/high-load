project = "kenshi-taxi-prod"
env     = "prod"
sites = {
  europe-west1    = { zones = ["europe-west1-b", "europe-west1-c", "europe-west1-d"], backup = "europe-west4" }
  europe-west4    = { zones = ["europe-west4-a", "europe-west4-b", "europe-west4-c"] }
  us-east1        = { zones = ["us-east1-b", "us-east1-c", "us-east1-d"], backup = "us-east4" }
  us-east4        = { zones = ["us-east4-a", "us-east4-b", "us-east4-c"] }
  asia-northeast1 = { zones = ["asia-northeast1-a", "asia-northeast1-b", "asia-northeast1-c"], backup = "asia-northeast2" }
  asia-northeast2 = { zones = ["asia-northeast2-a", "asia-northeast2-b", "asia-northeast2-c"] }
}
machine        = "n2-standard-32"
nodes_per_zone = 58
pg_shards      = 32
pg_tier        = "db-custom-16-65536"
pg_disk_gb     = 1024
redis_shards   = 64
redis_node     = "REDIS_HIGHMEM_MEDIUM"
track_nodes    = 48
