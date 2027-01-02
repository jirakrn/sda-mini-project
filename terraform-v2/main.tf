# Isolated Phase 5 (V2) Google Cloud infrastructure.
# Provisions a zonal GKE cluster with Cluster Autoscaler and a dedicated Edge
# Client VM #2 (sda-iot-client-vm). Reads existing Phase 1-4 VPC and Pub/Sub
# resources via data sources so it never modifies terraform/terraform.tfstate.

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
  zone    = var.zone
}

locals {
  v2_apis = toset([
    "container.googleapis.com",
    "compute.googleapis.com",
    "iam.googleapis.com",
    "monitoring.googleapis.com",
    "pubsub.googleapis.com",
    "storage.googleapis.com",
    "iap.googleapis.com",
  ])

  common_labels = {
    project    = var.name_prefix
    phase      = "phase5-v2"
    managed-by = "terraform-v2"
  }
}

resource "google_project_service" "v2_apis" {
  for_each = local.v2_apis

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# Read-only references to the existing Phase 1-4 network and Pub/Sub topic.
data "google_compute_network" "existing_vpc" {
  name    = var.existing_vpc_name
  project = var.project_id
}

data "google_compute_subnetwork" "existing_subnet" {
  name    = var.existing_subnet_name
  region  = var.region
  project = var.project_id
}

data "google_pubsub_topic" "existing_telemetry" {
  name    = var.pubsub_topic_name
  project = var.project_id
}

# ==============================================================================
# 1. GKE ZONAL CLUSTER (FREE CONTROL PLANE) + CLUSTER AUTOSCALER (1 -> 3 NODES)
# ==============================================================================

resource "google_service_account" "gke_node" {
  account_id   = "${var.name_prefix}-v2-gke-node"
  display_name = "SDA Phase 5 GKE worker node service account"

  depends_on = [google_project_service.v2_apis]
}

resource "google_project_iam_member" "gke_node_roles" {
  for_each = toset([
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
    "roles/monitoring.viewer",
    "roles/artifactregistry.reader",
  ])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.gke_node.email}"
}

# Zonal cluster in asia-southeast1-b qualifies for the free GKE control plane tier.
resource "google_container_cluster" "primary" {
  name                     = "${var.name_prefix}-gke"
  location                 = var.zone
  network                  = data.google_compute_network.existing_vpc.id
  subnetwork               = data.google_compute_subnetwork.existing_subnet.id
  remove_default_node_pool = true
  initial_node_count       = 1
  deletion_protection      = false
  resource_labels          = local.common_labels

  ip_allocation_policy {}

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS"]
  }

  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
  }

  depends_on = [
    google_project_service.v2_apis,
    google_project_iam_member.gke_node_roles,
  ]
}

resource "google_container_node_pool" "primary_nodes" {
  name               = "${var.name_prefix}-v2-pool"
  location           = var.zone
  cluster            = google_container_cluster.primary.name
  initial_node_count = var.gke_initial_nodes

  autoscaling {
    min_node_count = var.gke_min_nodes
    max_node_count = var.gke_max_nodes
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  node_config {
    machine_type    = var.gke_machine_type
    disk_size_gb    = var.gke_disk_size_gb
    disk_type       = "pd-balanced"
    spot            = var.gke_use_spot
    service_account = google_service_account.gke_node.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    labels          = local.common_labels
    tags            = ["${var.name_prefix}-gke-node"]

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    metadata = {
      disable-legacy-endpoints = "true"
    }
  }
}

# ==============================================================================
# 2. EDGE CLIENT VM #2 (sda-iot-client-vm) — RUNS SIMULATOR + MOSQUITTO + BRIDGE
# ==============================================================================

resource "google_service_account" "client_vm" {
  account_id   = "${var.name_prefix}-client-vm"
  display_name = "SDA Edge Client VM #2 service account"

  depends_on = [google_project_service.v2_apis]
}

resource "google_pubsub_topic_iam_member" "client_vm_publisher" {
  project = var.project_id
  topic   = data.google_pubsub_topic.existing_telemetry.name
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:${google_service_account.client_vm.email}"
}

resource "google_project_iam_member" "client_vm_observability" {
  for_each = toset([
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
  ])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.client_vm.email}"
}

# Allow SSH to Client VM #2 only via Google Cloud IAP (no public SSH port).
resource "google_compute_firewall" "client_vm_iap_ssh" {
  name          = "${var.name_prefix}-client-vm-allow-iap-ssh"
  network       = data.google_compute_network.existing_vpc.id
  direction     = "INGRESS"
  priority      = 1000
  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["${var.name_prefix}-client-vm"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

resource "google_compute_instance" "client_vm" {
  name                      = "${var.name_prefix}-client-vm"
  machine_type              = var.client_vm_machine_type
  zone                      = var.zone
  tags                      = ["${var.name_prefix}-client-vm"]
  allow_stopping_for_update = true
  labels                    = local.common_labels

  boot_disk {
    initialize_params {
      image = var.client_vm_boot_image
      size  = var.client_vm_disk_size_gb
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = data.google_compute_subnetwork.existing_subnet.id

    access_config {}
  }

  service_account {
    email  = google_service_account.client_vm.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  metadata = {
    enable-oslogin     = "TRUE"
    serial-port-enable = "FALSE"
  }

  metadata_startup_script = <<-EOF
    #!/usr/bin/env bash
    set -euo pipefail
    export DEBIAN_FRONTEND=noninteractive
    if ! command -v docker >/dev/null 2>&1; then
      apt-get update -y
      apt-get install -y --no-install-recommends ca-certificates curl git make docker.io
      systemctl enable --now docker
    fi
    if [ ! -d /opt/sda-mini-project ]; then
      git clone --branch "${var.git_branch}" --single-branch "${var.git_repo_url}" /opt/sda-mini-project
    fi
    if ! command -v pixi >/dev/null 2>&1 && [ ! -x /usr/local/bin/pixi ]; then
      curl -fsSL https://pixi.sh/install.sh | PIXI_HOME=/usr/local sh
    fi
  EOF

  lifecycle {
    ignore_changes = [metadata_startup_script]
  }

  depends_on = [
    google_project_service.v2_apis,
    google_pubsub_topic_iam_member.client_vm_publisher,
  ]
}

# ==============================================================================
# 3. PRIVATE CLOUD STORAGE BACKUP BUCKET FOR GKE POSTGRESQL DUMPS (7-DAY TTL)
# ==============================================================================

resource "google_storage_bucket" "v2_backups" {
  name                        = "${var.project_id}-${var.name_prefix}-v2-backups"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true
  labels                      = local.common_labels

  lifecycle_rule {
    condition {
      age = 7
    }
    action {
      type = "Delete"
    }
  }

  depends_on = [google_project_service.v2_apis]
}

# Allow the GKE backup CronJob (via Workload Identity) to upload dumps to v2_backups only.
resource "google_storage_bucket_iam_member" "gke_backup_writer" {
  bucket = google_storage_bucket.v2_backups.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.gke_node.email}"
}

resource "google_service_account_iam_member" "pg_backup_workload_identity" {
  service_account_id = google_service_account.gke_node.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[thingsboard/pg-backup-sa]"

  depends_on = [google_container_cluster.primary]
}

# ==============================================================================
# 4. SCHEDULED DAILY DISK SNAPSHOT POLICY (V2 CLIENT VM, 3-DAY RETENTION)
# ==============================================================================

resource "google_compute_resource_policy" "v2_snapshot_schedule" {
  name   = "${var.name_prefix}-v2-daily-snapshot"
  region = var.region

  snapshot_schedule_policy {
    schedule {
      daily_schedule {
        days_in_cycle = 1
        start_time    = "04:00"
      }
    }

    retention_policy {
      max_retention_days    = 3
      on_source_disk_delete = "APPLY_RETENTION_POLICY"
    }

    snapshot_properties {
      storage_locations = [var.region]
      labels            = local.common_labels
      guest_flush       = false
    }
  }

  depends_on = [google_project_service.v2_apis]
}

resource "google_compute_disk_resource_policy_attachment" "client_vm_boot_disk" {
  name = google_compute_resource_policy.v2_snapshot_schedule.name
  disk = google_compute_instance.client_vm.name
  zone = google_compute_instance.client_vm.zone
}
