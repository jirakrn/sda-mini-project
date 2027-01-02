#!/usr/bin/env bash
# Prepare and guide the Phase 5 Dual-Client Pub/Sub -> Cloud Function -> GKE demo.
# Syncs device tokens to Secret Manager, points the Cloud Function to the live GKE
# LoadBalancer IP (with max-instances=10), and prints synchronized client commands.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT_ID="${GCP_PROJECT_ID:-sda-iot-240-229-042-098-135}"
REGION="${GCP_REGION:-asia-southeast1}"
FUNCTION_NAME="${TB_FUNCTION_NAME:-sda-iot-telemetry-ingest}"
DEVICES="${SIMULATOR_DEVICES:-20}"
MAX_INSTANCES="${FN_MAX_INSTANCES:-10}"
RESTORE_URL="${TB_RESTORE_URL:-https://iot.jirakornsukmee.com}"

action="${1:-prepare}"

case "${action}" in
    prepare)
        if ! command -v kubectl >/dev/null 2>&1; then
            echo "kubectl is required." >&2
            exit 1
        fi
        LB_IP="${GKE_LB_IP:-}"
        if [[ -z "${LB_IP}" ]]; then
            for _ in $(seq 1 36); do
                LB_IP="$(kubectl -n thingsboard get svc tb-router-lb -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
                if [[ -n "${LB_IP}" ]]; then
                    break
                fi
                echo "Waiting for tb-router-lb external IP..."
                sleep 5
            done
        fi
        if [[ -z "${LB_IP}" ]]; then
            echo "Could not resolve tb-router-lb external IP. Deploy k8s first with 'make k8s-deploy'." >&2
            exit 1
        fi
        GKE_URL="http://${LB_IP}"

        echo "=== 1. Provisioning ${DEVICES} devices on ${GKE_URL} and syncing Secret Manager ==="
        TB_BASE_URL="${GKE_URL}" GCP_PROJECT_ID="${PROJECT_ID}" \
            pixi run --locked python "${REPO_ROOT}/scripts/sync_device_tokens.py" --devices "${DEVICES}"

        echo "=== 2. Pointing Cloud Function Gen 2 (${FUNCTION_NAME}) to ${GKE_URL} (max-instances=${MAX_INSTANCES}) ==="
        gcloud run services update "${FUNCTION_NAME}" \
            --region="${REGION}" \
            --project="${PROJECT_ID}" \
            --max-instances="${MAX_INSTANCES}" \
            --update-env-vars="TB_BASE_URL=${GKE_URL}"

        cat <<EOF

=== READY FOR DUAL-CLIENT PUB/SUB -> GKE DEMO ===
Target GKE LoadBalancer: ${GKE_URL}

Terminal 1 (Watch HPA & Pods):
  kubectl -n thingsboard get hpa -w

Terminal 2 (Client #1 — Local Laptop Edge Bridge + Simulator, 50 msg/s):
  make edge-up
  GCP_PROJECT_ID=${PROJECT_ID} EDGE_BRIDGE_BATCH_SIZE=25 make edge-bridge &
  TB_BASE_URL=${GKE_URL} MQTT_HOST=127.0.0.1 MQTT_PORT=1884 MQTT_TOPIC=telemetry \\
    pixi run --locked python -m simulator --devices 10 --interval 0.2 --count 600 --payload-format raw

Terminal 3 (Client #2 — GCE sda-iot-client-vm, 100 msg/s):
  make client-vm-ssh
  cd /opt/sda-mini-project && make edge-up
  GCP_PROJECT_ID=${PROJECT_ID} USE_GCE_METADATA=true EDGE_BRIDGE_BATCH_SIZE=25 /usr/local/bin/pixi run --locked python scripts/edge_bridge.py &
  TB_BASE_URL=${GKE_URL} MQTT_HOST=127.0.0.1 MQTT_PORT=1884 MQTT_TOPIC=telemetry \\
    /usr/local/bin/pixi run --locked python -m simulator --devices 20 --interval 0.2 --count 600 --payload-format raw

When finished, restore Cloud Function back to Phase 3 HTTPS domain:
  ./scripts/run_v2_pubsub_demo.sh restore
EOF
        ;;
    restore)
        echo "=== Restoring Cloud Function Gen 2 (${FUNCTION_NAME}) to ${RESTORE_URL} (max-instances=3) ==="
        gcloud run services update "${FUNCTION_NAME}" \
            --region="${REGION}" \
            --project="${PROJECT_ID}" \
            --max-instances=3 \
            --update-env-vars="TB_BASE_URL=${RESTORE_URL}"
        echo "Restored ${FUNCTION_NAME} -> ${RESTORE_URL}"
        ;;
    *)
        echo "Usage: $0 [prepare|restore]" >&2
        exit 1
        ;;
esac
