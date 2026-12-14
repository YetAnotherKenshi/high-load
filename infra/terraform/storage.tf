resource "google_compute_global_address" "sql" {
  name          = "${local.prefix}-sql"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 16
  network       = google_compute_network.vpc.id
}

resource "google_service_networking_connection" "sql" {
  network                 = google_compute_network.vpc.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.sql.name]
}

resource "google_sql_database_instance" "primary" {
  for_each         = local.shards
  name             = "${local.prefix}-${each.key}"
  region           = each.value.region
  database_version = "POSTGRES_16"
  depends_on       = [google_service_networking_connection.sql]
  settings {
    edition           = "ENTERPRISE"
    tier              = var.pg_tier
    disk_type         = "PD_SSD"
    disk_size         = var.pg_disk_gb
    availability_type = local.prod ? "REGIONAL" : "ZONAL"
    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.vpc.id
      ssl_mode        = "ENCRYPTED_ONLY"
    }
    location_preference {
      zone = var.sites[each.value.region].zones[0]
    }
    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = true
    }
  }
}

resource "google_sql_database_instance" "standby" {
  for_each             = { for key, shard in local.shards : key => shard if local.prod }
  name                 = "${local.prefix}-${each.key}-dr"
  region               = each.value.backup
  database_version     = "POSTGRES_16"
  master_instance_name = google_sql_database_instance.primary[each.key].name
  settings {
    edition           = "ENTERPRISE"
    tier              = var.pg_tier
    disk_type         = "PD_SSD"
    disk_size         = var.pg_disk_gb
    availability_type = "REGIONAL"
    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.vpc.id
      ssl_mode        = "ENCRYPTED_ONLY"
    }
  }
}

resource "google_network_connectivity_service_connection_policy" "cache" {
  for_each      = var.sites
  name          = "${local.prefix}-redis-${each.key}"
  location      = each.key
  network       = google_compute_network.vpc.id
  service_class = "gcp-memorystore-redis"
  psc_config { subnetworks = [google_compute_subnetwork.site[each.key].id] }
}

resource "google_redis_cluster" "cache" {
  for_each                = var.sites
  name                    = "${local.prefix}-redis"
  region                  = each.key
  shard_count             = var.redis_shards
  replica_count           = local.prod ? 1 : 0
  node_type               = var.redis_node
  transit_encryption_mode = "TRANSIT_ENCRYPTION_MODE_SERVER_AUTHENTICATION"
  psc_configs { network = google_compute_network.vpc.id }
  zone_distribution_config {
    mode = local.prod ? "MULTI_ZONE" : "SINGLE_ZONE"
    zone = local.prod ? null : each.value.zones[0]
  }
  depends_on = [google_network_connectivity_service_connection_policy.cache]
}

resource "google_bigtable_instance" "tracks" {
  for_each = var.sites
  name     = "${local.prefix}-${each.key}"
  dynamic "cluster" {
    for_each = toset(each.value.zones)
    content {
      cluster_id   = "tracks-${cluster.value}"
      zone         = cluster.value
      num_nodes    = var.track_nodes
      storage_type = "SSD"
    }
  }
}

resource "google_bigtable_table" "points" {
  for_each      = google_bigtable_instance.tracks
  instance_name = each.value.name
  name          = "tracks_by_ride"
  column_family { family = "p" }
}

resource "google_bigtable_gc_policy" "ttl" {
  for_each      = google_bigtable_table.points
  instance_name = each.value.instance_name
  table         = each.value.name
  column_family = "p"
  max_age { duration = "8760h" }
}

data "google_project" "taxi" {
  project_id = var.project
}

resource "google_project_iam_member" "tracks" {
  for_each = {
    geo-api  = "roles/bigtable.user"
    ride-api = "roles/bigtable.reader"
  }
  project = var.project
  role    = each.value
  member  = "principal://iam.googleapis.com/projects/${data.google_project.taxi.number}/locations/global/workloadIdentityPools/${var.project}.svc.id.goog/subject/ns/taxi/sa/${each.key}"
}
