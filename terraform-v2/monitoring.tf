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
            title = "1. ปริมาณข้อความ IoT เข้า Pub/Sub (msg/s) — รับข้อมูลจาก 2 Clients"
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
            title = "2. อัตราคำขอ HTTP เข้า GKE (req/s) — 2xx สำเร็จ vs 4xx/5xx ผิดพลาด"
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
            title = "3. Scale ชั้น 1: Cloud Run (0->10) — ขยายตัว Serverless ตามโหลด"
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
            title = "4. Scale ชั้น 2: K8s HPA (2->6 Pods) — จำนวน Pod ที่ขยายเพิ่มจริง"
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
            title = "5. เกณฑ์ทริกเกอร์ HPA (เส้นแดง 0.6 = CPU 60%) — ทะลุเมื่อไรขยาย Pod ทันที"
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
            title = "6. Scale ชั้น 3: CPU โหนด GKE (1->3 เครื่อง) — Cluster Autoscaler"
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
            title = "7. ความหน่วงการตอบกลับ (Latency p50 & p95 ms) — วัดความเร็วเซิร์ฟเวอร์"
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
            title = "8. คิวข้อความค้างใน Pub/Sub (Backlog) — ตรวจคอขวด (ลดกลับ 0 เมื่อระบายหมด)"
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
            title = "9. CPU ราย Pod (vCPU) — ดูชื่อ Pod เปลี่ยนตัวใหม่ตอน Self-Healing"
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
            title = "10. ปริมาณทราฟฟิกเครือข่ายเข้าแต่ละ Pod (Bytes/sec)"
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
            title = "11. การใช้หน่วยความจำ RAM ราย Pod (Bytes) — ตรวจอาการหน่วยความจำเต็ม"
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
            title = "12. CPU เครื่องยิงโหลดที่ 2 (sda-iot-client-vm) — ยืนยันการยิงโหลดบน Cloud"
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
        },

        # ---------------- ROW 25: THAI READING GUIDE ----------------
        {
          xPos   = 0
          yPos   = 25
          width  = 12
          height = 5
          widget = {
            title = "คู่มือวิธีอ่านกราฟและหน้าที่ของแต่ละแผง (SDA Hybrid IoT Platform V2)"
            text = {
              format  = "MARKDOWN"
              content = <<-EOT
                ### วิธีอ่านกราฟทั้ง 12 แผงระหว่าง Demo / Load Test
                - **กราฟ 1–2 (ทราฟฟิกและ Throughput):** กราฟ 1 ดูจำนวนข้อความ IoT เข้า Pub/Sub (`~220 msg/s`) | กราฟ 2 ดูคำขอ `HTTP 2xx OK` ที่ยิงเข้า GKE จริง (`~175 req/s`)
                - **กราฟ 3 (Auto-Scale ชั้น 1 — Cloud Run):** แท่งสีฟ้า = instance ที่ทำงานจริง (`0 -> 10`) | แท่งเขียว = Warm Standby | หดกลับเป็น `0` อัตโนมัติเมื่อหยุดยิง
                - **กราฟ 4–5 (Auto-Scale ชั้น 2 — Kubernetes HPA):** เมื่อเส้น CPU ของ `tb-http-transport` ในกราฟ 5 **ทะลุเส้นประแดง 0.6 (60%)** -> กราฟ 4 จะเด้งเพิ่มจำนวน Pod (`2 -> 6`) ทันที
                - **กราฟ 6 (Auto-Scale ชั้น 3 — GKE Nodes):** แสดงเส้น CPU % ของ Worker Node ทั้ง 3 เครื่อง (`e2-standard-2`) ที่ Cluster Autoscaler ขยายมารับโหลดร่วมกัน
                - **กราฟ 7–8 (Latency & Queue Backlog):** กราฟ 7 วัดความเร็วตอบกลับ p50/p95 (ms) | กราฟ 8 ดูคิวค้างใน Pub/Sub (ช่วยกันข้อมูลหายช่วงโหลดพุ่ง และลดกลับ `0` เมื่อระบายเสร็จ)
                - **กราฟ 9–11 (Pod รายตัว — CPU / Network / RAM):** แสดงชื่อ Pod จริง (`kafka-0`, `postgres-0`, `tb-http-transport-...`) ใช้โชว์ตอนลบ Pod (Self-Healing) จะเห็นเส้นชื่อเดิมดับและชื่อใหม่ขึ้นแทนทันที
                - **กราฟ 12 (Edge Client VM #2):** ยืนยันว่าเครื่อง `sda-iot-client-vm` บน GCP กำลังช่วยยิงโหลดคู่กับ Laptop จริง
              EOT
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

# Optional email notification channel for all Cloud Monitoring alert policies.
resource "google_monitoring_notification_channel" "email" {
  count = var.alert_notification_email != "" ? 1 : 0

  project      = var.project_id
  display_name = "SDA Operations Email Alerts"
  type         = "email"
  labels = {
    email_address = var.alert_notification_email
  }

  depends_on = [google_project_service.v2_apis]
}

# Alert Policy 1: GKE LoadBalancer Uptime Check Failure.
resource "google_monitoring_alert_policy" "gke_lb_uptime" {
  count = var.gke_lb_ip != "" ? 1 : 0

  project               = var.project_id
  display_name          = "SDA Alert — GKE LoadBalancer Health Check Failed"
  combiner              = "OR"
  enabled               = true
  user_labels           = local.common_labels
  notification_channels = var.alert_notification_email != "" ? [google_monitoring_notification_channel.email[0].id] : []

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
    content   = "แจ้งเตือน: GKE LoadBalancer (/healthz) ไม่ตอบสนองเกิน 2 นาที — ตรวจสอบด้วยคำสั่ง 'kubectl -n thingsboard get pods,svc' และเช็ก Failover ไปยังโหนดสำรอง (The GKE tb-router-lb /healthz endpoint failed global uptime checks for 2 minutes.)"
    mime_type = "text/markdown"
  }

  depends_on = [google_monitoring_uptime_check_config.gke_lb_health]
}

# Alert Policy 2: High GKE Worker Node CPU Utilization (> 70%).
resource "google_monitoring_alert_policy" "gke_node_high_cpu" {
  project               = var.project_id
  display_name          = "SDA Alert — GKE Worker Node CPU > 70%"
  combiner              = "OR"
  enabled               = true
  user_labels           = local.common_labels
  notification_channels = var.alert_notification_email != "" ? [google_monitoring_notification_channel.email[0].id] : []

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
    content   = "แจ้งเตือน: GKE Worker Node มีการใช้ CPU เกิน 70% ต่อเนื่อง 2 นาที — ตรวจสอบการขยายตัวของ HPA และ Cluster Autoscaler (A GKE worker node exceeded 70% CPU for 2 minutes.)"
    mime_type = "text/markdown"
  }

  depends_on = [google_project_service.v2_apis]
}

# Alert Policy 3: Cloud Pub/Sub Telemetry Backlog (> 500 unacked messages).
resource "google_monitoring_alert_policy" "pubsub_backlog" {
  project               = var.project_id
  display_name          = "SDA Alert — Pub/Sub Telemetry Backlog > 500"
  combiner              = "OR"
  enabled               = true
  user_labels           = local.common_labels
  notification_channels = var.alert_notification_email != "" ? [google_monitoring_notification_channel.email[0].id] : []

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
    content   = "แจ้งเตือน: คิวข้อความใน Cloud Pub/Sub ค้างเกิน 500 ข้อความต่อเนื่อง 2 นาที — ตรวจสอบ Cloud Run logs และอัตราการรับข้อมูลของ ThingsBoard (Cloud Pub/Sub has more than 500 undelivered telemetry messages.)"
    mime_type = "text/markdown"
  }

  depends_on = [google_project_service.v2_apis]
}
