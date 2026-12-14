project = "kenshi-taxi-dev"
env     = "dev"
sites = {
  europe-west1 = { zones = ["europe-west1-b"] }
}
machine        = "e2-standard-2"
nodes_per_zone = 1
pg_shards      = 1
pg_tier        = "db-f1-micro"
pg_disk_gb     = 10
redis_shards   = 1
redis_node     = "REDIS_SHARED_CORE_NANO"
track_nodes    = 1
