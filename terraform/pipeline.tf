# Phase 2 serverless pipeline: Pub/Sub topic, least-privilege service accounts,
# Secret Manager device token map, and Cloud Function Gen 2 ingestion service.

locals {
  tb_base_url = var.tb_base_url != "" ? var.tb_base_url : (
    var.enable_tls ? "https://${local.effective_domain}" : "http://${google_compute_address.vm_ip.address}"
  )

  fn_project_roles = toset([
    "roles/logging.logWriter",
    "roles/run.invoker",
    "roles/eventarc.eventReceiver",
  ])
}

# Create the Pub/Sub topic that receives telemetry from the edge broker.
resource "google_pubsub_topic" "telemetry" {
  name   = var.telemetry_topic_name
  labels = local.common_labels

  depends_on = [google_project_service.apis]
}

# Keep a pull subscription for manual inspection during Phase 2 debugging.
resource "google_pubsub_subscription" "telemetry_debug" {
  name  = "${var.telemetry_topic_name}-debug"
  topic = google_pubsub_topic.telemetry.id

  message_retention_duration = "3600s"
  ack_deadline_seconds       = 20
}

# Create a least-privilege service account for the edge MQTT-to-Pub/Sub bridge.
resource "google_service_account" "edge_publisher" {
  account_id   = "${var.name_prefix}-edge-pub"
  display_name = "Edge telemetry Pub/Sub publisher"

  depends_on = [google_project_service.apis]
}

resource "google_pubsub_topic_iam_member" "edge_publisher" {
  topic  = google_pubsub_topic.telemetry.name
  role   = "roles/pubsub.publisher"
  member = "serviceAccount:${google_service_account.edge_publisher.email}"
}

# Create a dedicated service account for the telemetry Cloud Function.
resource "google_service_account" "telemetry_fn" {
  account_id   = "${var.name_prefix}-telemetry-fn"
  display_name = "Telemetry ingestion Cloud Function"

  depends_on = [google_project_service.apis]
}

resource "google_project_iam_member" "telemetry_fn_roles" {
  for_each = local.fn_project_roles

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.telemetry_fn.email}"
}

# Store the JSON map of device names to ThingsBoard access tokens in Secret Manager.
# Update the secret version with `gcloud secrets versions add` after creating devices.
resource "google_secret_manager_secret" "device_tokens" {
  secret_id = "${var.name_prefix}-device-tokens"
  labels    = local.common_labels

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "device_tokens_initial" {
  secret      = google_secret_manager_secret.device_tokens.id
  secret_data = "{}"

  lifecycle {
    ignore_changes = [secret_data]
  }
}

resource "google_secret_manager_secret_iam_member" "fn_device_tokens" {
  secret_id = google_secret_manager_secret.device_tokens.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.telemetry_fn.email}"
}

# Package and upload the Cloud Function source code from functions/.
resource "google_storage_bucket" "function_source" {
  name                        = "${var.project_id}-${var.name_prefix}-fn-source"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true
  labels                      = local.common_labels

  depends_on = [google_project_service.apis]
}

data "archive_file" "telemetry_function" {
  type        = "zip"
  source_dir  = "${path.module}/../functions"
  output_path = "${path.module}/.terraform/telemetry-function.zip"
  excludes    = ["__pycache__", "*.pyc", ".pytest_cache"]
}

resource "google_storage_bucket_object" "telemetry_function" {
  name   = "telemetry-function-${data.archive_file.telemetry_function.output_md5}.zip"
  bucket = google_storage_bucket.function_source.name
  source = data.archive_file.telemetry_function.output_path
}

# Deploy the Cloud Function Gen 2 triggered by the telemetry Pub/Sub topic.
resource "google_cloudfunctions2_function" "telemetry_ingest" {
  name        = "${var.name_prefix}-telemetry-ingest"
  location    = var.region
  description = "Validate Pub/Sub telemetry and forward it to ThingsBoard REST API."
  labels      = local.common_labels

  build_config {
    runtime     = "python312"
    entry_point = "ingest_telemetry"

    source {
      storage_source {
        bucket = google_storage_bucket.function_source.name
        object = google_storage_bucket_object.telemetry_function.name
      }
    }
  }

  service_config {
    available_memory      = "256M"
    timeout_seconds       = 30
    min_instance_count    = 0
    max_instance_count    = 3
    service_account_email = google_service_account.telemetry_fn.email

    environment_variables = {
      TB_BASE_URL = local.tb_base_url
    }

    secret_environment_variables {
      key        = "TB_DEVICE_TOKENS"
      project_id = var.project_id
      secret     = google_secret_manager_secret.device_tokens.secret_id
      version    = "latest"
    }
  }

  # Keep retry_policy = RETRY_POLICY_DO_NOT_RETRY to avoid retry storms without a DLQ.
  # Trade-off: transient ThingsBoard outages drop affected messages.
  event_trigger {
    trigger_region        = var.region
    event_type            = "google.cloud.pubsub.topic.v1.messagePublished"
    pubsub_topic          = google_pubsub_topic.telemetry.id
    retry_policy          = "RETRY_POLICY_DO_NOT_RETRY"
    service_account_email = google_service_account.telemetry_fn.email
  }

  depends_on = [
    google_project_service.apis,
    google_project_iam_member.telemetry_fn_roles,
    google_secret_manager_secret_iam_member.fn_device_tokens,
    google_secret_manager_secret_version.device_tokens_initial,
  ]
}
