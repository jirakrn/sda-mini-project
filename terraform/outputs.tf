# Output values used by scripts/deploy and operators.

output "project_id" {
  description = "Google Cloud project ID."
  value       = var.project_id
}

output "region" {
  description = "Google Cloud region."
  value       = var.region
}

output "zone" {
  description = "Google Cloud zone of the VM."
  value       = google_compute_instance.vm.zone
}

output "vm_name" {
  description = "Name of the Compute Engine VM."
  value       = google_compute_instance.vm.name
}

output "static_ip" {
  description = "Static external IPv4 address of the VM."
  value       = google_compute_address.vm_ip.address
}

output "service_account_email" {
  description = "Email address of the VM service account."
  value       = google_service_account.vm.email
}

output "pg_password_secret_id" {
  description = "Secret Manager ID for the PostgreSQL password."
  value       = google_secret_manager_secret.postgres_password.secret_id
}

output "web_endpoint" {
  description = "Web endpoint for ThingsBoard (HTTPS when enable_tls is true)."
  value       = var.enable_tls ? "https://${local.effective_domain}" : "http://${google_compute_address.vm_ip.address}"
}

output "mqtt_endpoint" {
  description = "MQTT endpoint for ThingsBoard (port 8883 with TLS when enable_tls is true)."
  value       = var.enable_tls ? "${local.effective_domain}:8883" : "${google_compute_address.vm_ip.address}:1883"
}

output "enable_tls" {
  description = "Whether HTTPS and MQTT over TLS are enabled on the VM."
  value       = var.enable_tls
}

output "domain_name" {
  description = "Domain name configured for TLS certificates."
  value       = local.effective_domain
}

output "tls_email" {
  description = "Email address for Let's Encrypt registration (empty if unset)."
  value       = var.tls_email
}

output "ssh_command" {
  description = "IAP SSH command to connect to the VM."
  value       = "gcloud compute ssh ${google_compute_instance.vm.name} --project=${var.project_id} --zone=${google_compute_instance.vm.zone} --tunnel-through-iap"
}

output "telemetry_topic" {
  description = "Google Cloud Pub/Sub topic name for telemetry."
  value       = google_pubsub_topic.telemetry.name
}

output "telemetry_function_name" {
  description = "Cloud Function name that forwards Pub/Sub telemetry to ThingsBoard."
  value       = google_cloudfunctions2_function.telemetry_ingest.name
}

output "edge_publisher_sa_email" {
  description = "Service account email for the edge Pub/Sub publisher."
  value       = google_service_account.edge_publisher.email
}

output "device_tokens_secret_id" {
  description = "Secret Manager ID storing the JSON map of device access tokens."
  value       = google_secret_manager_secret.device_tokens.secret_id
}

output "backup_bucket" {
  description = "Private Cloud Storage bucket storing PostgreSQL backups."
  value       = google_storage_bucket.backups.name
}

output "snapshot_policy_name" {
  description = "GCE daily disk snapshot resource policy attached to the VM boot disk."
  value       = google_compute_resource_policy.vm_snapshot_schedule.name
}
