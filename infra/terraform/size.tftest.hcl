mock_provider "google" {}

run "capacity" {
  command = plan
  assert {
    condition = (
      length(google_container_cluster.gke) == (local.prod ? 6 : 1) &&
      length(google_sql_database_instance.primary) == (local.prod ? 96 : 1) &&
      length(google_sql_database_instance.standby) == (local.prod ? 96 : 0) &&
      alltrue([for pool in google_container_node_pool.apps :
        pool.node_count * length(pool.node_locations) == (local.prod ? 174 : 1)
      ])
    )
    error_message = "Cluster or shard count differs from the capacity plan."
  }
}
