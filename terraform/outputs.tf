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
  description = "HTTP endpoint for ThingsBoard (no TLS)."
  value       = "http://${google_compute_address.vm_ip.address}"
}

output "mqtt_endpoint" {
  description = "Plain MQTT endpoint for ThingsBoard (no TLS)."
  value       = "${google_compute_address.vm_ip.address}:1883"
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
