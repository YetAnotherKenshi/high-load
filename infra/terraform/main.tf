variable "project" { type = string }
variable "env" { type = string }
variable "sites" {
  type = map(object({
    zones  = list(string)
    backup = optional(string)
  }))
}
variable "machine" { type = string }
variable "nodes_per_zone" { type = number }
variable "pg_shards" { type = number }
variable "pg_tier" { type = string }
variable "pg_disk_gb" { type = number }
variable "redis_shards" { type = number }
variable "redis_node" { type = string }
variable "track_nodes" { type = number }

provider "google" {
  project = var.project
}

locals {
  prod    = var.env == "prod"
  prefix  = "taxi-${var.env}"
  regions = keys(var.sites)
  shards = merge([for region, site in var.sites : {
    for i in range(var.pg_shards) : "${region}-${i}" => {
      region = region
      backup = site.backup
    } if site.backup != null || !local.prod
  }]...)
}

resource "google_compute_network" "vpc" {
  name                    = local.prefix
  auto_create_subnetworks = false
  routing_mode            = "GLOBAL"
}

resource "google_compute_subnetwork" "site" {
  for_each                 = var.sites
  name                     = local.prefix
  region                   = each.key
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = cidrsubnet("10.0.0.0/12", 8, index(local.regions, each.key))
  private_ip_google_access = true
  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = cidrsubnet("10.32.0.0/11", 4, index(local.regions, each.key))
  }
  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = cidrsubnet("10.16.0.0/12", 8, index(local.regions, each.key))
  }
}

resource "google_compute_router" "router" {
  for_each = var.sites
  name     = local.prefix
  region   = each.key
  network  = google_compute_network.vpc.id
}

resource "google_compute_router_nat" "egress" {
  for_each                           = google_compute_router.router
  name                               = local.prefix
  router                             = each.value.name
  region                             = each.key
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"
}

resource "google_compute_address" "ingress" {
  for_each     = var.sites
  name         = "${local.prefix}-ingress"
  region       = each.key
  address_type = "EXTERNAL"
}

resource "google_compute_firewall" "webhook" {
  name          = "${local.prefix}-webhook"
  network       = google_compute_network.vpc.id
  source_ranges = [for region in local.regions : cidrsubnet("172.16.0.0/16", 12, index(local.regions, region))]
  target_tags   = [local.prefix]
  allow {
    protocol = "tcp"
    ports    = ["15017", "10250", "8443"]
  }
}

resource "google_container_cluster" "gke" {
  for_each                 = var.sites
  name                     = local.prefix
  location                 = local.prod ? each.key : each.value.zones[0]
  node_locations           = each.value.zones
  network                  = google_compute_network.vpc.id
  subnetwork               = google_compute_subnetwork.site[each.key].id
  remove_default_node_pool = true
  initial_node_count       = 1
  release_channel { channel = "REGULAR" }
  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }
  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = false
    master_ipv4_cidr_block  = cidrsubnet("172.16.0.0/16", 12, index(local.regions, each.key))
  }
  workload_identity_config { workload_pool = "${var.project}.svc.id.goog" }
  addons_config {
    gce_persistent_disk_csi_driver_config { enabled = true }
  }
}

resource "google_container_node_pool" "apps" {
  for_each       = google_container_cluster.gke
  name           = "apps"
  location       = each.value.location
  cluster        = each.value.name
  node_locations = var.sites[each.key].zones
  node_count     = var.nodes_per_zone
  node_config {
    machine_type = var.machine
    disk_type    = "pd-balanced"
    disk_size_gb = 100
    tags         = [local.prefix]
    oauth_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
    workload_metadata_config { mode = "GKE_METADATA" }
  }
}
