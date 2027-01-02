# Outputs for Phase 5 (V2) GKE cluster and Edge Client VM #2.

output "gke_cluster_name" {
  description = "Name of the GKE cluster."
  value       = google_container_cluster.primary.name
}

output "gke_cluster_zone" {
  description = "Zone of the GKE cluster."
  value       = google_container_cluster.primary.location
}

output "gke_get_credentials_command" {
  description = "Command to configure kubectl for the GKE cluster."
  value       = "gcloud container clusters get-credentials ${google_container_cluster.primary.name} --zone=${google_container_cluster.primary.location} --project=${var.project_id}"
}

output "client_vm_name" {
  description = "Name of Edge Client VM #2."
  value       = google_compute_instance.client_vm.name
}

output "client_vm_service_account" {
  description = "Least-privilege service account attached to Edge Client VM #2."
  value       = google_service_account.client_vm.email
}

output "client_vm_ssh_command" {
  description = "IAP-tunneled SSH command for Edge Client VM #2."
  value       = "gcloud compute ssh ${google_compute_instance.client_vm.name} --zone=${var.zone} --project=${var.project_id} --tunnel-through-iap"
}

output "monitoring_dashboard_url" {
  description = "Direct Google Cloud Console URL for the SDA V2 Cloud Monitoring Dashboard."
  value       = "https://console.cloud.google.com/monitoring/dashboards/builder/${basename(google_monitoring_dashboard.sda_v2.id)}?project=${var.project_id}"
}

output "monitoring_alerts_url" {
  description = "Direct Google Cloud Console URL for Cloud Monitoring Alert Policies."
  value       = "https://console.cloud.google.com/monitoring/alerting?project=${var.project_id}"
}

output "v2_backup_bucket" {
  description = "Private Cloud Storage bucket storing GKE PostgreSQL backups."
  value       = google_storage_bucket.v2_backups.name
}

output "v2_snapshot_schedule" {
  description = "Daily GCE disk snapshot schedule attached to Client VM #2."
  value       = google_compute_resource_policy.v2_snapshot_schedule.name
}

output "alert_notification_channel" {
  description = "Cloud Monitoring email notification channel ID (empty if alert_notification_email is unset)."
  value       = var.alert_notification_email != "" ? google_monitoring_notification_channel.email[0].id : ""
}
