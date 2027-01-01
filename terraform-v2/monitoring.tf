# Google Cloud Monitoring resources for Phase 5 (V2):
# - Custom 12-panel observability & load-testing dashboard (Traffic req/s, Latency,
#   3-layer Auto-Scaling, HPA 60% trigger line, Pod CPU/RAM/Network, Client VM #2, Backlog)
# - HTTP Uptime Check for the GKE LoadBalancer (/healthz)
# - 3 Alert Policies (LB uptime failure, high GKE node CPU, Pub/Sub backlog)

resource "google_monitoring_dashboard" "sda_v2" {
  project = var.project_id

  dashboard_json = jsonencode({
    displayName = "SDA Hybrid IoT Platform — Live Traffic, Auto-Scaling & GKE Capacity"
    mosaicLayout = {
      columns = 12
      tiles = [
        # ---------------- ROW 0: INCOMING TRAFFIC & SERVER REQ/S ----------------
        {
          xPos   = 0
          yPos   = 0
          width  = 6
          height = 4
          widget = {
            title = "1. IoT Traffic In — Pub/Sub Messages/sec"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"pubsub.googleapis.com/topic/send_message_operation_count\" AND resource.type=\"pubsub_topic\" AND resource.label.topic_id=\"${var.pubsub_topic_name}\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "Total IoT Messages / sec"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"pubsub.googleapis.com/topic/send_request_count\" AND resource.type=\"pubsub_topic\" AND resource.label.topic_id=\"${var.pubsub_topic_name}\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "Batch API POSTs / sec (25 msg/batch)"
                }
              ]
              yAxis = {
                label = "Messages / sec"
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
            title = "2. Server Throughput — HTTP Requests/sec to GKE"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"run.googleapis.com/request_count\" AND resource.type=\"cloud_run_revision\" AND resource.label.service_name=\"${var.name_prefix}-telemetry-ingest\" AND metric.label.response_code_class=\"2xx\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                      }
                    }
                  }
                  plotType       = "STACKED_AREA"
                  legendTemplate = "HTTP 2xx OK (req/sec)"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"run.googleapis.com/request_count\" AND resource.type=\"cloud_run_revision\" AND resource.label.service_name=\"${var.name_prefix}-telemetry-ingest\" AND metric.label.response_code_class!=\"2xx\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                      }
                    }
                  }
                  plotType       = "STACKED_AREA"
                  legendTemplate = "HTTP 4xx/5xx Errors (req/sec)"
                }
              ]
              yAxis = {
                label = "Requests / sec"
                scale = "LINEAR"
              }
            }
          }
        },

        # ---------------- ROW 4: CLOUD RUN & K8S HPA POD SCALING COUNTS ----------------
        {
          xPos   = 0
          yPos   = 4
          width  = 6
          height = 5
          widget = {
            title = "3. Scale Layer 1 — Cloud Function Instances (0 -> 10)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"run.googleapis.com/container/instance_count\" AND resource.type=\"cloud_run_revision\" AND resource.label.service_name=\"${var.name_prefix}-telemetry-ingest\" AND metric.label.state=\"active\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MAX"
                        crossSeriesReducer = "REDUCE_SUM"
                      }
                    }
                  }
                  plotType       = "STACKED_BAR"
                  legendTemplate = "Active Instances (Processing Load)"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"run.googleapis.com/container/instance_count\" AND resource.type=\"cloud_run_revision\" AND resource.label.service_name=\"${var.name_prefix}-telemetry-ingest\" AND metric.label.state=\"idle\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MAX"
                        crossSeriesReducer = "REDUCE_SUM"
                      }
                    }
                  }
                  plotType       = "STACKED_BAR"
                  legendTemplate = "Idle Instances (Warm Standby)"
                }
              ]
              yAxis = {
                label = "Instances"
                scale = "LINEAR"
              }
            }
          }
        },
        {
          xPos   = 6
          yPos   = 4
          width  = 6
          height = 5
          widget = {
            title = "4. Scale Layer 2 (HPA) — Active K8s Pod Count (2 -> 6)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/uptime\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\" AND resource.label.container_name=\"tb-http-transport\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MAX"
                        crossSeriesReducer = "REDUCE_COUNT"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "tb-http-transport (HPA: 2 -> 6 Pods)"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/uptime\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\" AND resource.label.container_name=\"tb-mqtt-transport\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MAX"
                        crossSeriesReducer = "REDUCE_COUNT"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "tb-mqtt-transport (HPA: 2 -> 4 Pods)"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/uptime\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\" AND resource.label.container_name=\"tb-web-ui\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MAX"
                        crossSeriesReducer = "REDUCE_COUNT"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "tb-web-ui (HPA: 2 -> 4 Pods)"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/uptime\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\" AND resource.label.container_name=\"tb-js-executor\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MAX"
                        crossSeriesReducer = "REDUCE_COUNT"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "tb-js-executor (HPA: 2 -> 4 Pods)"
                }
              ]
              yAxis = {
                label = "Running Pods"
                scale = "LINEAR"
              }
            }
          }
        },

        # ---------------- ROW 9: HPA 60% TRIGGER & GKE NODE SCALING ----------------
        {
          xPos   = 0
          yPos   = 9
          width  = 6
          height = 4
          widget = {
            title = "5. HPA Trigger — Pod CPU Ratio (0.6 = 60% Scale-Up)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/cpu/request_utilization\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\" AND resource.label.container_name=\"tb-http-transport\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MEAN"
                        crossSeriesReducer = "REDUCE_MEAN"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "tb-http-transport CPU Ratio"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/cpu/request_utilization\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\" AND resource.label.container_name=\"tb-mqtt-transport\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MEAN"
                        crossSeriesReducer = "REDUCE_MEAN"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "tb-mqtt-transport CPU Ratio"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/cpu/request_utilization\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\" AND resource.label.container_name=\"tb-web-ui\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MEAN"
                        crossSeriesReducer = "REDUCE_MEAN"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "tb-web-ui CPU Ratio"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/container/cpu/request_utilization\" AND resource.type=\"k8s_container\" AND resource.label.namespace_name=\"thingsboard\" AND resource.label.container_name=\"tb-js-executor\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MEAN"
                        crossSeriesReducer = "REDUCE_MEAN"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "tb-js-executor CPU Ratio"
                }
              ]
              thresholds = [
                {
                  label = "HPA 60% Trigger"
                  value = 0.6
                }
              ]
              yAxis = {
                label = "CPU / Requested CPU"
                scale = "LINEAR"
              }
            }
          }
        },
        {
          xPos   = 6
          yPos   = 9
          width  = 6
          height = 4
          widget = {
            title = "6. Scale Layer 3 — GKE Worker Nodes CPU % (1 -> 3 Nodes)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"compute.googleapis.com/instance/cpu/utilization\" AND resource.type=\"gce_instance\" AND metric.label.instance_name=starts_with(\"gke-${var.name_prefix}-gke\")"
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MEAN"
                        crossSeriesReducer = "REDUCE_MEAN"
                        groupByFields      = ["metric.label.instance_name"]
                      }
                    }
                  }
                  plotType = "LINE"
                }
              ]
              yAxis = {
                label = "CPU Utilization"
                scale = "LINEAR"
              }
            }
          }
        },

        # ---------------- ROW 13: SERVER LATENCY & PUB/SUB BACKLOG ----------------
        {
          xPos   = 0
          yPos   = 13
          width  = 6
          height = 4
          widget = {
            title = "7. Server Latency — Ingestion Response Time (p50 & p95 ms)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"run.googleapis.com/request_latencies\" AND resource.type=\"cloud_run_revision\" AND resource.label.service_name=\"${var.name_prefix}-telemetry-ingest\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_PERCENTILE_50"
                        crossSeriesReducer = "REDUCE_MEAN"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "p50 Median Latency (ms)"
                },
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"run.googleapis.com/request_latencies\" AND resource.type=\"cloud_run_revision\" AND resource.label.service_name=\"${var.name_prefix}-telemetry-ingest\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_PERCENTILE_95"
                        crossSeriesReducer = "REDUCE_MAX"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "p95 Tail Latency (ms)"
                }
              ]
              yAxis = {
                label = "Latency (ms)"
                scale = "LINEAR"
              }
            }
          }
        },
        {
          xPos   = 6
          yPos   = 13
          width  = 6
          height = 4
          widget = {
            title = "8. Queue Backlog — Pub/Sub Undelivered Messages"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"pubsub.googleapis.com/subscription/num_undelivered_messages\" AND resource.type=\"pubsub_subscription\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MAX"
                        crossSeriesReducer = "REDUCE_MAX"
                        groupByFields      = ["resource.label.subscription_id"]
                      }
                    }
                  }
                  plotType = "LINE"
                }
              ]
              yAxis = {
                label = "Backlog Messages"
                scale = "LINEAR"
              }
            }
          }
        },

        # ---------------- ROW 17: PER-POD CPU CORES & NETWORK BANDWIDTH ----------------
        {
          xPos   = 0
          yPos   = 17
          width  = 6
          height = 4
          widget = {
            title = "9. Individual Pod CPU (vCPU — Shows Pod Names on Self-Heal)"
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
                  plotType = "LINE"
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
          xPos   = 6
          yPos   = 17
          width  = 6
          height = 4
          widget = {
            title = "10. Individual Pod Network In (Bytes/sec)"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"kubernetes.io/pod/network/received_bytes_count\" AND resource.type=\"k8s_pod\" AND resource.label.namespace_name=\"thingsboard\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_RATE"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["resource.label.pod_name"]
                      }
                    }
                  }
                  plotType = "STACKED_AREA"
                }
              ]
              yAxis = {
                label = "Bytes / sec"
                scale = "LINEAR"
              }
            }
          }
        },

        # ---------------- ROW 21: POD MEMORY & CLIENT VM #2 ----------------
        {
          xPos   = 0
          yPos   = 21
          width  = 6
          height = 4
          widget = {
            title = "11. Individual Pod RAM Usage (Bytes)"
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
                  plotType = "LINE"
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
          yPos   = 21
          width  = 6
          height = 4
          widget = {
            title = "12. Edge Client VM #2 (sda-iot-client-vm) CPU %"
            xyChart = {
              dataSets = [
                {
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "metric.type=\"compute.googleapis.com/instance/cpu/utilization\" AND resource.type=\"gce_instance\" AND metric.label.instance_name=\"${var.name_prefix}-client-vm\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_MEAN"
                        crossSeriesReducer = "REDUCE_MEAN"
                      }
                    }
                  }
                  plotType       = "LINE"
                  legendTemplate = "sda-iot-client-vm (Cloud Load Generator #2)"
                }
              ]
              yAxis = {
                label = "CPU Utilization"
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

  lifecycle {
    create_before_destroy = true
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
