# Google Cloud Monitoring resources for Phase 5 (V2):
# - Custom 6-panel observability dashboard (GKE nodes, K8s pods, Client VM #2, Pub/Sub, Cloud Run)
# - HTTP Uptime Check for the GKE LoadBalancer (/healthz)
# - 3 Alert Policies (LB uptime failure, high GKE node CPU, Pub/Sub backlog)

resource "google_monitoring_dashboard" "sda_v2" {
  project = var.project_id

  dashboard_json = jsonencode({
    displayName = "SDA Hybrid IoT Platform — GKE, Client VM #2 & Serverless"
    mosaicLayout = {
      columns = 12
      tiles = [
        {
          xPos   = 0
          yPos   = 0
          width  = 6
          height = 4
          widget = {
            title = "GKE Worker Nodes CPU Utilization"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"compute.googleapis.com/instance/cpu/utilization\" AND resource.type=\"gce_instance\" AND metric.label.instance_name=starts_with(\"gke-${var.name_prefix}-gke\")"
                      aggregation = {
                        alignmentPeriod  = "60s"
                        perSeriesAligner = "ALIGN_MEAN"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "Node: $${metric.label.instance_name}"
                }
              ]
              yAxis = {
                label = "CPU Utilization"
                scale = "LINEAR"
              }
            }
          }
        },
        {
          xPos   = 6
          yPos   = 0
          width  = 6
          height = 4
          widget = {
            title = "GKE ThingsBoard Pods CPU Core Usage"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/cpu/core_usage_time\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["resource.label.pod_name"]
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "Pod: $${resource.label.pod_name}"
                }
              ]
              yAxis = {
                label = "vCPU Cores"
                scale = "LINEAR"
              }
            }
          }
        },
        {
          xPos   = 0
          yPos   = 4
          width  = 6
          height = 4
          widget = {
            title = "GKE ThingsBoard Pods Memory Usage"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/memory/used_bytes\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MEAN"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["resource.label.pod_name"]
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "Pod: $${resource.label.pod_name}"
                }
              ]
              yAxis = {
                label = "Memory (Bytes)"
                scale = "LINEAR"
              }
            }
          }
        },
        {
          xPos   = 6
          yPos   = 4
          width  = 6
          height = 4
          widget = {
            title = "Edge Client VM #2 (sda-iot-client-vm) CPU Utilization"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"compute.googleapis.com/instance/cpu/utilization\" AND resource.type=\"gce_instance\" AND metric.label.instance_name=\"${var.name_prefix}-client-vm\""
                      aggregation = {
                        alignmentPeriod  = "60s"
                        perSeriesAligner = "ALIGN_MEAN"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "Client VM: $${metric.label.instance_name}"
                }
              ]
              yAxis = {
                label = "CPU Utilization"
                scale = "LINEAR"
              }
            }
          }
        },
        {
          xPos   = 0
          yPos   = 8
          width  = 6
          height = 4
          widget = {
            title = "Cloud Pub/Sub Publish Requests (telemetry)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"pubsub.googleapis.com/topic/send_request_count\" AND resource.type=\"pubsub_topic\" AND resource.label.topic_id=\"${var.pubsub_topic_name}\""
                      aggregation = {
                        alignmentPeriod  = "60s"
                        perSeriesAligner = "ALIGN_RATE"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "Topic: $${resource.label.topic_id}"
                }
              ]
              yAxis = {
                label = "Requests / sec"
                scale = "LINEAR"
              }
            }
          }
        },
        {
          xPos   = 6
          yPos   = 8
          width  = 6
          height = 4
          widget = {
            title = "Cloud Function Gen 2 / Cloud Run Active Instances"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"run.googleapis.com/container/instance_count\" AND resource.type=\"cloud_run_revision\" AND resource.label.service_name=\"${var.name_prefix}-telemetry-ingest\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MAX"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["metric.label.state"]
                      }
                    }
                  }
                  plotType       = "STACKED_BAR"
                  legendTemplate = "Cloud Run ($${metric.label.state})"
                }
              ]
              yAxis = {
                label = "Instances"
                scale = "LINEAR"
              }
            }
          }
        }
      ]
    }
  })

  depends_on = [google_project_service.v2_apis]
}

# Global HTTP Uptime Check probing the GKE tb-router-lb /healthz endpoint every 60s.
resource "google_monitoring_uptime_check_config" "gke_lb_health" {
  count = var.gke_lb_ip != "" ? 1 : 0

  project      = var.project_id
  display_name = "SDA GKE LoadBalancer Health (/healthz)"
  timeout      = "10s"
  period       = "60s"

  http_check {
    path         = "/healthz"
    port         = 80
    use_ssl      = false
    validate_ssl = false
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = var.gke_lb_ip
    }
  }

  content_matchers {
    content = "ok"
    matcher = "CONTAINS_STRING"
  }

  depends_on = [google_project_service.v2_apis]
}

# Alert Policy 1: GKE LoadBalancer Uptime Check Failure.
resource "google_monitoring_alert_policy" "gke_lb_uptime" {
  count = var.gke_lb_ip != "" ? 1 : 0

  project      = var.project_id
  display_name = "SDA Alert — GKE LoadBalancer Health Check Failed"
  combiner     = "OR"
  enabled      = true
  user_labels  = local.common_labels

  conditions {
    display_name = "GKE LoadBalancer /healthz failed"
    condition_threshold {
      filter          = "metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND resource.type=\"uptime_url\" AND metric.label.check_id=\"${google_monitoring_uptime_check_config.gke_lb_health[0].uptime_check_id}\""
      comparison      = "COMPARISON_LT"
      threshold_value = 1
      duration        = "120s"
      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_FRACTION_TRUE"
        cross_series_reducer = "REDUCE_MEAN"
      }
    }
  }

  documentation {
    content   = "The GKE tb-router-lb /healthz endpoint failed global uptime checks for 2 minutes. Inspect 'kubectl -n thingsboard get pods,svc'."
    mime_type = "text/markdown"
  }

  depends_on = [google_monitoring_uptime_check_config.gke_lb_health]
}

# Alert Policy 2: High GKE Worker Node CPU Utilization (> 70%).
resource "google_monitoring_alert_policy" "gke_node_high_cpu" {
  project      = var.project_id
  display_name = "SDA Alert — GKE Worker Node CPU > 70%"
  combiner     = "OR"
  enabled      = true
  user_labels  = local.common_labels

  conditions {
    display_name = "GKE worker node CPU utilization exceeds 70%"
    condition_threshold {
      filter          = "metric.type=\"compute.googleapis.com/instance/cpu/utilization\" AND resource.type=\"gce_instance\" AND metric.label.instance_name=starts_with(\"gke-${var.name_prefix}-gke\")"
      comparison      = "COMPARISON_GT"
      threshold_value = 0.70
      duration        = "120s"
      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MEAN"
      }
    }
  }

  documentation {
    content   = "A GKE worker node exceeded 70% CPU for 2 minutes. Verify HPA pod scaling and Cluster Autoscaler status."
    mime_type = "text/markdown"
  }

  depends_on = [google_project_service.v2_apis]
}

# Alert Policy 3: Cloud Pub/Sub Telemetry Backlog (> 500 unacked messages).
resource "google_monitoring_alert_policy" "pubsub_backlog" {
  project      = var.project_id
  display_name = "SDA Alert — Pub/Sub Telemetry Backlog > 500"
  combiner     = "OR"
  enabled      = true
  user_labels  = local.common_labels

  conditions {
    display_name = "Undelivered telemetry messages exceed 500"
    condition_threshold {
      filter          = "metric.type=\"pubsub.googleapis.com/subscription/num_undelivered_messages\" AND resource.type=\"pubsub_subscription\""
      comparison      = "COMPARISON_GT"
      threshold_value = 500
      duration        = "120s"
      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MAX"
      }
    }
  }

  documentation {
    content   = "Cloud Pub/Sub has more than 500 undelivered telemetry messages. Check Cloud Function Gen 2 logs and ThingsBoard ingestion throughput."
    mime_type = "text/markdown"
  }

  depends_on = [google_project_service.v2_apis]
}
