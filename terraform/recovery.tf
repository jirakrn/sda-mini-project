# Phase 4 recovery infrastructure: private Cloud Storage backup bucket with
# scoped VM access and a daily GCE boot-disk snapshot schedule.

# Private bucket storing compressed PostgreSQL dumps from scripts/backup.
resource "google_storage_bucket" "backups" {
  name                        = "${var.project_id}-${var.name_prefix}-backups"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true
  labels                      = local.common_labels

  # Auto-expire old dumps after 7 days to keep FinOps storage cost near zero.
  lifecycle_rule {
    condition {
      age = 7
    }
    action {
      type = "Delete"
    }
  }

  depends_on = [google_project_service.apis]
}

# Allow the VM service account to upload and read backups in this bucket only.
resource "google_storage_bucket_iam_member" "vm_backup_writer" {
  bucket = google_storage_bucket.backups.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.vm.email}"
}

resource "google_storage_bucket_iam_member" "vm_backup_reader" {
  bucket = google_storage_bucket.backups.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.vm.email}"
}

# Automated daily GCE disk snapshot schedule (retains 3 days of snapshots).
resource "google_compute_resource_policy" "vm_snapshot_schedule" {
  name   = "${var.name_prefix}-daily-snapshot"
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

  depends_on = [google_project_service.apis]
}

# Attach the daily snapshot schedule to the ThingsBoard VM boot disk.
resource "google_compute_disk_resource_policy_attachment" "vm_boot_disk" {
  name = google_compute_resource_policy.vm_snapshot_schedule.name
  disk = google_compute_instance.vm.name
  zone = google_compute_instance.vm.zone
}
