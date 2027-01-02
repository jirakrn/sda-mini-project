# Input variables for isolated Phase 5 (V2) Terraform deployment.

variable "project_id" {
  description = "Google Cloud project ID."
  type        = string
}

variable "region" {
  description = "Google Cloud region."
  type        = string
  default     = "asia-southeast1"
}

variable "zone" {
  description = "Google Cloud zone for the zonal GKE cluster and Client VM #2."
  type        = string
  default     = "asia-southeast1-b"
}

variable "name_prefix" {
  description = "Resource name prefix shared with Phase 1-4."
  type        = string
  default     = "sda-iot"
}

variable "existing_vpc_name" {
  description = "Existing Phase 1 VPC network name."
  type        = string
  default     = "sda-iot-vpc"
}

variable "existing_subnet_name" {
  description = "Existing Phase 1 subnetwork name."
  type        = string
  default     = "sda-iot-subnet"
}

variable "pubsub_topic_name" {
  description = "Existing Phase 2 Pub/Sub telemetry topic name."
  type        = string
  default     = "telemetry"
}

variable "gke_machine_type" {
  description = "Worker node machine type for ThingsBoard CE microservices (Option B)."
  type        = string
  default     = "e2-standard-2"
}

variable "gke_initial_nodes" {
  description = "Initial worker node count in the GKE node pool."
  type        = number
  default     = 2
}

variable "gke_min_nodes" {
  description = "Minimum worker node count for GKE Cluster Autoscaler."
  type        = number
  default     = 1
}

variable "gke_max_nodes" {
  description = "Maximum worker node count for GKE Cluster Autoscaler."
  type        = number
  default     = 3
}

variable "gke_disk_size_gb" {
  description = "Boot disk size in GB for each GKE worker node."
  type        = number
  default     = 40
}

variable "gke_use_spot" {
  description = "Use Spot VMs for GKE worker nodes to minimize FinOps cost during testing."
  type        = bool
  default     = true
}

variable "client_vm_machine_type" {
  description = "Machine type for Edge Client VM #2."
  type        = string
  default     = "e2-small"
}

variable "client_vm_boot_image" {
  description = "OS boot image for Edge Client VM #2."
  type        = string
  default     = "debian-cloud/debian-12"
}

variable "client_vm_disk_size_gb" {
  description = "Boot disk size in GB for Edge Client VM #2."
  type        = number
  default     = 20
}

variable "git_repo_url" {
  description = "Git repository URL cloned onto Edge Client VM #2."
  type        = string
  default     = "https://github.com/jirakrn/sda-mini-project.git"
}

variable "git_branch" {
  description = "Git branch cloned onto Edge Client VM #2."
  type        = string
  default     = "main"
}

variable "gke_lb_ip" {
  description = "External IPv4 address of the GKE tb-router-lb LoadBalancer for Cloud Monitoring Uptime Checks."
  type        = string
  default     = ""
}

variable "alert_notification_email" {
  description = "Optional email address for Google Cloud Monitoring alert notifications (set in local terraform.tfvars; do not commit personal emails)."
  type        = string
  default     = ""
}
