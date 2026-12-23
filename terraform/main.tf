# Google Cloud infrastructure for Phase 1: VPC, firewall rules, static IP,
# least-privilege service account, Secret Manager password, and Compute Engine VM.

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.4"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
  zone    = var.zone
}

locals {
  required_apis = toset([
    "artifactregistry.googleapis.com",
    "cloudbuild.googleapis.com",
    "cloudfunctions.googleapis.com",
    "compute.googleapis.com",
    "eventarc.googleapis.com",
    "iam.googleapis.com",
    "pubsub.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
    "storage.googleapis.com",
    "iap.googleapis.com",
  ])

  vm_project_roles = toset([
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
  ])

  common_labels = {
    project    = var.name_prefix
    managed-by = "terraform"
  }

  effective_domain = var.domain_name != "" ? var.domain_name : "${replace(google_compute_address.vm_ip.address, ".", "-")}.sslip.io"
  mqtt_ports       = var.enable_tls ? ["8883"] : ["1883", "8883"]
}

# Enable required Google Cloud APIs so Terraform works in a clean project.
resource "google_project_service" "apis" {
  for_each = local.required_apis

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# Create a dedicated Virtual Private Cloud (VPC) instead of the default network.
resource "google_compute_network" "vpc" {
  name                    = "${var.name_prefix}-vpc"
  auto_create_subnetworks = false

  depends_on = [google_project_service.apis]
}

# Create one subnet with Private Google Access for Secret Manager and APIs.
resource "google_compute_subnetwork" "subnet" {
  name                     = "${var.name_prefix}-subnet"
  ip_cidr_range            = var.subnet_cidr
  region                   = var.region
  network                  = google_compute_network.vpc.id
  private_ip_google_access = true
}

# Reserve a static external IPv4 address for the VM.
resource "google_compute_address" "vm_ip" {
  name   = "${var.name_prefix}-ip"
  region = var.region

  depends_on = [google_project_service.apis]
}

# Allow SSH only from configured ranges (Google Cloud IAP by default).
resource "google_compute_firewall" "allow_ssh" {
  name          = "${var.name_prefix}-allow-ssh"
  network       = google_compute_network.vpc.id
  direction     = "INGRESS"
  priority      = 1000
  source_ranges = var.ssh_source_ranges
  target_tags   = [var.vm_network_tag]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

# Allow HTTP and HTTPS traffic to the ThingsBoard VM.
resource "google_compute_firewall" "allow_web" {
  name          = "${var.name_prefix}-allow-web"
  network       = google_compute_network.vpc.id
  direction     = "INGRESS"
  priority      = 1000
  source_ranges = var.web_source_ranges
  target_tags   = [var.vm_network_tag]

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }
}

# Allow MQTT over TLS (8883) when TLS is enabled, or plain MQTT (1883) and 8883 otherwise.
resource "google_compute_firewall" "allow_mqtt" {
  name          = "${var.name_prefix}-allow-mqtt"
  network       = google_compute_network.vpc.id
  direction     = "INGRESS"
  priority      = 1000
  source_ranges = var.mqtt_source_ranges
  target_tags   = [var.vm_network_tag]

  allow {
    protocol = "tcp"
    ports    = local.mqtt_ports
  }
}

# Create a dedicated least-privilege service account for the VM.
resource "google_service_account" "vm" {
  account_id   = "${var.name_prefix}-vm"
  display_name = "ThingsBoard VM service account"

  depends_on = [google_project_service.apis]
}

# Grant only logging and monitoring write permissions at the project level.
resource "google_project_iam_member" "vm_observability" {
  for_each = local.vm_project_roles

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.vm.email}"
}

# Generate a 32-character alphanumeric password for PostgreSQL on the VM.
# Avoid shell and Docker Compose interpolation characters in the generated value.
resource "random_password" "postgres" {
  length  = 32
  special = false
}

# Store the PostgreSQL password in Google Secret Manager.
resource "google_secret_manager_secret" "postgres_password" {
  secret_id = "${var.name_prefix}-pg-password"
  labels    = local.common_labels

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "postgres_password" {
  secret      = google_secret_manager_secret.postgres_password.id
  secret_data = random_password.postgres.result
}

# Grant the VM service account read access to this secret only.
resource "google_secret_manager_secret_iam_member" "vm_postgres_password" {
  secret_id = google_secret_manager_secret.postgres_password.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.vm.email}"
}

# Grant optional team members IAP tunnel and OS Admin Login access to the VM.
resource "google_project_iam_member" "ssh_iap_users" {
  for_each = toset(var.ssh_admin_members)

  project = var.project_id
  role    = "roles/iap.tunnelResourceAccessor"
  member  = each.value
}

resource "google_project_iam_member" "ssh_os_admins" {
  for_each = toset(var.ssh_admin_members)

  project = var.project_id
  role    = "roles/compute.osAdminLogin"
  member  = each.value
}

# Create the Compute Engine VM that runs the Docker Compose stack.
resource "google_compute_instance" "vm" {
  name                      = "${var.name_prefix}-vm"
  machine_type              = var.machine_type
  zone                      = var.zone
  tags                      = [var.vm_network_tag]
  allow_stopping_for_update = true
  labels                    = local.common_labels

  boot_disk {
    initialize_params {
      image = var.boot_image
      size  = var.boot_disk_size_gb
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.subnet.id

    access_config {
      nat_ip = google_compute_address.vm_ip.address
    }
  }

  service_account {
    email  = google_service_account.vm.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  # Use OS Login for IAM-managed SSH access and disable serial console access.
  metadata = {
    enable-oslogin     = "TRUE"
    serial-port-enable = "FALSE"
  }

  depends_on = [
    google_project_service.apis,
    google_secret_manager_secret_iam_member.vm_postgres_password,
  ]
}
