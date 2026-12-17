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
  description = "HTTP endpoint for ThingsBoard in Phase 1."
  value       = "http://${google_compute_address.vm_ip.address}"
}

output "mqtt_endpoint" {
  description = "MQTT endpoint for ThingsBoard in Phase 1."
  value       = "${google_compute_address.vm_ip.address}:1883"
}

output "ssh_command" {
  description = "IAP SSH command to connect to the VM."
  value       = "gcloud compute ssh ${google_compute_instance.vm.name} --project=${var.project_id} --zone=${google_compute_instance.vm.zone} --tunnel-through-iap"
}
