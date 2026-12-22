# Input variables for the Google Cloud VM infrastructure.

variable "project_id" {
  description = "Google Cloud project ID."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.project_id))
    error_message = "project_id must be a valid Google Cloud project ID."
  }
}

variable "region" {
  description = "Google Cloud region for the network and static IP."
  type        = string
  default     = "asia-southeast1"
}

variable "zone" {
  description = "Google Cloud zone for the virtual machine (VM)."
  type        = string
  default     = "asia-southeast1-b"
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
  default     = "sda-iot"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,18}[a-z0-9]$", var.name_prefix))
    error_message = "name_prefix must use lowercase letters, digits, and hyphens."
  }
}

variable "machine_type" {
  description = "Compute Engine machine type for the ThingsBoard VM."
  type        = string
  default     = "e2-medium"
}

variable "boot_image" {
  description = "Operating system image for the VM boot disk."
  type        = string
  default     = "debian-cloud/debian-12"
}

variable "boot_disk_size_gb" {
  description = "Boot disk size in gigabytes (GB)."
  type        = number
  default     = 30

  validation {
    condition     = var.boot_disk_size_gb >= 20 && var.boot_disk_size_gb <= 200
    error_message = "boot_disk_size_gb must be between 20 and 200."
  }
}

variable "subnet_cidr" {
  description = "IPv4 CIDR block for the Virtual Private Cloud (VPC) subnet."
  type        = string
  default     = "10.10.0.0/24"
}

variable "vm_network_tag" {
  description = "Network tag that attaches firewall rules to the ThingsBoard VM."
  type        = string
  default     = "thingsboard-vm"
}

variable "ssh_source_ranges" {
  description = "Allowed IPv4 CIDR ranges for SSH on port 22. Defaults to Google Cloud Identity-Aware Proxy (IAP)."
  type        = list(string)
  default     = ["35.235.240.0/20"]
}

variable "web_source_ranges" {
  description = "Allowed IPv4 CIDR ranges for HTTP (80) and HTTPS (443)."
  type        = list(string)
  default     = ["127.0.0.1/32"]
}

variable "mqtt_source_ranges" {
  description = "Allowed IPv4 CIDR ranges for MQTT (1883) and MQTT over TLS (8883)."
  type        = list(string)
  default     = ["127.0.0.1/32"]
}

variable "ssh_admin_members" {
  description = "Optional IAM members who receive IAP tunnel and OS Admin Login access to the VM."
  type        = list(string)
  default     = []
}

variable "telemetry_topic_name" {
  description = "Google Cloud Pub/Sub topic name for incoming simulator telemetry."
  type        = string
  default     = "telemetry"
}

variable "tb_base_url" {
  description = "Optional override for the ThingsBoard base URL used by the Cloud Function."
  type        = string
  default     = ""
}

variable "enable_tls" {
  description = "Enable Nginx HTTPS (443) and MQTT over TLS (8883) on the VM."
  type        = bool
  default     = true
}

variable "domain_name" {
  description = "Custom domain name for TLS certificates. When empty and enable_tls is true, Terraform uses <static-ip>.sslip.io (shared domain subject to Let's Encrypt rate limits)."
  type        = string
  default     = ""

  validation {
    condition = (
      var.domain_name == "" ||
      can(regex("^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$", var.domain_name))
    )
    error_message = "domain_name must be empty or a valid fully qualified domain name."
  }
}

variable "tls_email" {
  description = "Optional email address for Let's Encrypt expiry notices (leave empty to register without email)."
  type        = string
  default     = ""
}
