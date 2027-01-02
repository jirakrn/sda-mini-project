#!/usr/bin/env bash
# Configure Nginx on sda-iot-vm (https://iot.jirakornsukmee.com) as the Layer-1
# External TLS 1.3 Hybrid Load Balancer in front of GKE (tb-router-lb) and
# optional Secondary PSU Proxmox VE (or local standby backup).
set -euo pipefail

export PATH="${HOME}/.pixi/bin:${HOME}/google-cloud-sdk/bin:${HOME}/Downloads/google-cloud-sdk/bin:/opt/homebrew/share/google-cloud-sdk/bin:/opt/homebrew/Caskroom/google-cloud-sdk/latest/google-cloud-sdk/bin:/opt/homebrew/bin:/usr/local/bin:${PATH}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=scripts/gcp_env.sh
source "${SCRIPT_DIR}/gcp_env.sh"

PROJECT_ID="${GCP_PROJECT_ID:-sda-iot-240-229-042-098-135}"
GCP_PROJECT_ID="${PROJECT_ID}"
resolve_gcp_env

DOMAIN_NAME="${CLOUD_TB_URL#https://}"
DOMAIN_NAME="${DOMAIN_NAME#http://}"
DOMAIN_NAME="${DOMAIN_NAME%%/*}"
DOMAIN_NAME="${DOMAIN_NAME%%:*}"
FUNCTION_NAME="${TB_FUNCTION_NAME:-sda-iot-telemetry-ingest}"
DEVICES="${SIMULATOR_DEVICES:-20}"

action="${1:-enable}"

wait_for_iap_ssh() {
    echo "Waiting for IAP SSH on ${VM_NAME} (${ZONE})..."
    local ok=0
    for _ in $(seq 1 24); do
        if gcloud compute ssh "${VM_NAME}" \
            --project="${PROJECT_ID}" \
            --zone="${ZONE}" \
            --tunnel-through-iap \
            --quiet \
            --command="true" >/dev/null 2>&1; then
            ok=1
            break
        fi
        sleep 5
    done
    if [[ "${ok}" -ne 1 ]]; then
        echo "Timed out waiting for IAP SSH on ${VM_NAME}." >&2
        exit 1
    fi
}

case "${action}" in
    enable)
        if ! command -v kubectl >/dev/null 2>&1; then
            echo "kubectl is required to resolve GKE tb-router-lb external IP." >&2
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
        if [[ -z "${LB_IP}" || ! "${LB_IP}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            echo "Invalid or missing GKE LoadBalancer IP: '${LB_IP}'. Deploy GKE first with 'make k8s-deploy'." >&2
            exit 1
        fi

        PROXMOX_HTTP="${PROXMOX_HTTP_UPSTREAM:-}"
        PROXMOX_MQTT="${PROXMOX_MQTT_UPSTREAM:-}"
        if [[ -n "${PROXMOX_HOST:-}" ]]; then
            PROXMOX_HTTP="${PROXMOX_HTTP:-${PROXMOX_HOST}:8080}"
            PROXMOX_MQTT="${PROXMOX_MQTT:-${PROXMOX_HOST}:1883}"
        fi

        echo "=== 1. Starting ${VM_NAME} (External TLS 1.3 Hybrid Load Balancer for ${DOMAIN_NAME}) ==="
        gcloud compute instances start "${VM_NAME}" --project="${PROJECT_ID}" --zone="${ZONE}"
        wait_for_iap_ssh

        echo "=== 2. Rendering Hybrid LB Nginx config on ${VM_NAME} -> GKE (${LB_IP}) ==="
        HYBRID_TEMPLATE_B64="$(base64 < "${REPO_ROOT}/proxy/nginx-hybrid-lb.conf.template" | tr -d '\n')"
        gcloud compute ssh "${VM_NAME}" \
            --project="${PROJECT_ID}" \
            --zone="${ZONE}" \
            --tunnel-through-iap \
            --quiet \
            --command="sudo bash -s -- '${DOMAIN_NAME}' '${LB_IP}' '${PROXMOX_HTTP}' '${PROXMOX_MQTT}' '${HYBRID_TEMPLATE_B64}'" <<'REMOTE_EOF'
set -euo pipefail

DOMAIN_NAME="$1"
LB_IP="$2"
PROXMOX_HTTP="$3"
PROXMOX_MQTT="$4"
TEMPLATE_B64="$5"
APP_DIR="/opt/sda-mini-project"

cd "${APP_DIR}"
if [[ -f proxy/nginx.conf && ! -f proxy/nginx.conf.v1.bak ]]; then
    cp proxy/nginx.conf proxy/nginx.conf.v1.bak
fi

DOMAIN_NAME="${DOMAIN_NAME}" \
LB_IP="${LB_IP}" \
PROXMOX_HTTP="${PROXMOX_HTTP}" \
PROXMOX_MQTT="${PROXMOX_MQTT}" \
TEMPLATE_B64="${TEMPLATE_B64}" \
python3 - <<'PY_EOF'
import base64
import os
from pathlib import Path

domain = os.environ["DOMAIN_NAME"]
lb_ip = os.environ["LB_IP"]
proxmox_http = os.environ["PROXMOX_HTTP"].strip()
proxmox_mqtt = os.environ["PROXMOX_MQTT"].strip()
template = base64.b64decode(os.environ["TEMPLATE_B64"]).decode("utf-8")

rendered = template.replace("${DOMAIN_NAME}", domain)
rendered = rendered.replace("${PRIMARY_K8S_UPSTREAM}", f"{lb_ip}:80")
rendered = rendered.replace("${PRIMARY_K8S_MQTT_UPSTREAM}", f"{lb_ip}:1883")

if proxmox_http:
    rendered = rendered.replace("${SECONDARY_PROXMOX_UPSTREAM}", proxmox_http)
else:
    rendered = rendered.replace(
        "server ${SECONDARY_PROXMOX_UPSTREAM} weight=1 max_fails=3 fail_timeout=15s;",
        "server thingsboard:8080 max_fails=3 fail_timeout=15s backup;",
    )

if proxmox_mqtt:
    rendered = rendered.replace("${SECONDARY_PROXMOX_MQTT_UPSTREAM}", proxmox_mqtt)
else:
    rendered = rendered.replace(
        "server ${SECONDARY_PROXMOX_MQTT_UPSTREAM} weight=1 max_fails=3 fail_timeout=15s;",
        "server thingsboard:1883 max_fails=3 fail_timeout=15s backup;",
    )

Path("proxy/nginx.conf").write_text(rendered, encoding="utf-8")
PY_EOF

docker compose -f compose.yaml -f compose.cloud.yaml up -d postgres thingsboard nginx
docker compose -f compose.yaml -f compose.cloud.yaml exec -T nginx sh -c 'nginx -t && nginx -s reload'
REMOTE_EOF

        echo "=== 3. Verifying HTTPS TLS 1.3 routing on https://${DOMAIN_NAME} -> GKE (${LB_IP}) ==="
        curl -sSI --max-time 15 "https://${DOMAIN_NAME}/" | grep -iE "^(HTTP/|x-upstream-addr:|strict-transport-security:)"

        echo "=== 4. Syncing ${DEVICES} GKE devices via https://${DOMAIN_NAME} & updating Cloud Function ==="
        if command -v pixi >/dev/null 2>&1; then
            TB_BASE_URL="https://${DOMAIN_NAME}" GCP_PROJECT_ID="${PROJECT_ID}" \
                pixi run --locked python "${REPO_ROOT}/scripts/sync_device_tokens.py" --devices "${DEVICES}"
        else
            TB_BASE_URL="https://${DOMAIN_NAME}" GCP_PROJECT_ID="${PROJECT_ID}" \
                "${REPO_ROOT}/.pixi/envs/default/bin/python" "${REPO_ROOT}/scripts/sync_device_tokens.py" --devices "${DEVICES}"
        fi

        gcloud run services update "${FUNCTION_NAME}" \
            --region="${REGION}" \
            --project="${PROJECT_ID}" \
            --max-instances=10 \
            --update-env-vars="TB_BASE_URL=https://${DOMAIN_NAME}"

        echo ""
        echo "=== HYBRID TLS LOAD BALANCER ACTIVE ==="
        echo "HTTPS Web UI & API: https://${DOMAIN_NAME} -> GKE (${LB_IP}:80)"
        echo "MQTTS TLS Port:     ${DOMAIN_NAME}:8883 -> GKE (${LB_IP}:1883)"
        ;;

    restore)
        echo "=== Restoring ${VM_NAME} Nginx to local V1 ThingsBoard container ==="
        gcloud compute instances start "${VM_NAME}" --project="${PROJECT_ID}" --zone="${ZONE}"
        wait_for_iap_ssh
        gcloud compute ssh "${VM_NAME}" \
            --project="${PROJECT_ID}" \
            --zone="${ZONE}" \
            --tunnel-through-iap \
            --quiet \
            --command="sudo bash -s -- '${DOMAIN_NAME}'" <<'REMOTE_EOF'
set -euo pipefail
DOMAIN_NAME="$1"
cd /opt/sda-mini-project
if [[ -f proxy/nginx.conf.v1.bak ]]; then
    cp proxy/nginx.conf.v1.bak proxy/nginx.conf
else
    DOMAIN_NAME="${DOMAIN_NAME}" python3 - <<'PY_EOF'
import os
from pathlib import Path
domain = os.environ["DOMAIN_NAME"]
tpl = Path("proxy/nginx.conf.template").read_text(encoding="utf-8")
Path("proxy/nginx.conf").write_text(tpl.replace("${DOMAIN_NAME}", domain), encoding="utf-8")
PY_EOF
fi
docker compose -f compose.yaml -f compose.cloud.yaml up -d postgres thingsboard nginx
docker compose -f compose.yaml -f compose.cloud.yaml exec -T nginx sh -c 'nginx -t && nginx -s reload'
REMOTE_EOF

        gcloud run services update "${FUNCTION_NAME}" \
            --region="${REGION}" \
            --project="${PROJECT_ID}" \
            --max-instances=3 \
            --update-env-vars="TB_BASE_URL=https://${DOMAIN_NAME}"
        echo "Restored https://${DOMAIN_NAME} back to V1 local ThingsBoard stack."
        ;;

    *)
        echo "Usage: $0 [enable|restore]" >&2
        exit 1
        ;;
esac
