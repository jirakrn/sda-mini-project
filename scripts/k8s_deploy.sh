#!/usr/bin/env bash
# Deploy ThingsBoard CE 4.3.1.9 microservices to the active Kubernetes context.
# Reads the PostgreSQL password from Secret Manager (when GCP_PROJECT_ID is set)
# or from TB_PG_PASSWORD so credentials never enter Git.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
K8S_DIR="${REPO_ROOT}/k8s"
NAMESPACE="thingsboard"
SECRET_NAME="tb-db-secret"
PG_SECRET_ID="${TB_PG_SECRET_ID:-sda-iot-pg-password}"

if ! command -v kubectl >/dev/null 2>&1; then
    echo "kubectl is required. Install kubectl or run 'gcloud components install kubectl'." >&2
    exit 1
fi

resolve_db_password() {
    if [[ -n "${TB_PG_PASSWORD:-}" ]]; then
        printf '%s' "${TB_PG_PASSWORD}"
        return 0
    fi
    if [[ -n "${GCP_PROJECT_ID:-}" ]] && command -v gcloud >/dev/null 2>&1; then
        gcloud secrets versions access latest \
            --secret="${PG_SECRET_ID}" \
            --project="${GCP_PROJECT_ID}"
        return 0
    fi
    echo "Set GCP_PROJECT_ID (to read Secret Manager '${PG_SECRET_ID}') or TB_PG_PASSWORD." >&2
    exit 1
}

action="${1:-deploy}"

case "${action}" in
    deploy)
        echo "=== 1. Creating namespace and ConfigMap ==="
        kubectl apply -f "${K8S_DIR}/00-namespace-config.yaml"

        echo "=== 2. Creating/updating Kubernetes DB secret ==="
        tmp_pw_file="$(mktemp)"
        chmod 600 "${tmp_pw_file}"
        trap 'rm -f "${tmp_pw_file}"' EXIT
        resolve_db_password > "${tmp_pw_file}"
        kubectl -n "${NAMESPACE}" create secret generic "${SECRET_NAME}" \
            --from-file="password=${tmp_pw_file}" \
            --dry-run=client -o yaml | kubectl apply -f -
        rm -f "${tmp_pw_file}"

        echo "=== 3. Deploying PostgreSQL, Redis, ZooKeeper, and Kafka ==="
        kubectl apply -f "${K8S_DIR}/01-thirdparty.yaml"
        kubectl -n "${NAMESPACE}" rollout status statefulset/postgres --timeout=300s
        kubectl -n "${NAMESPACE}" rollout status deployment/redis --timeout=180s
        kubectl -n "${NAMESPACE}" rollout status statefulset/zookeeper --timeout=180s
        kubectl -n "${NAMESPACE}" rollout status statefulset/kafka --timeout=300s

        echo "=== 4. Running ThingsBoard database initialization job ==="
        if ! kubectl -n "${NAMESPACE}" get job tb-db-setup >/dev/null 2>&1; then
            kubectl apply -f "${K8S_DIR}/02-tb-db-setup-job.yaml"
        fi
        kubectl -n "${NAMESPACE}" wait --for=condition=complete job/tb-db-setup --timeout=420s

        echo "=== 5. Deploying ThingsBoard Core, Microservices, HPA, and LoadBalancer ==="
        kubectl apply -f "${K8S_DIR}/03-tb-node.yaml"
        kubectl -n "${NAMESPACE}" rollout status statefulset/tb-node --timeout=420s
        kubectl apply -f "${K8S_DIR}/04-tb-microservices.yaml"
        kubectl apply -f "${K8S_DIR}/05-hpa.yaml"
        kubectl apply -f "${K8S_DIR}/06-ingress-lb.yaml"
        kubectl apply -f "${K8S_DIR}/07-pg-backup-cronjob.yaml"

        echo "=== 6. Waiting for tb-router rollout and LoadBalancer external IP ==="
        kubectl -n "${NAMESPACE}" rollout status deployment/tb-router --timeout=300s
        lb_ip=""
        for _ in $(seq 1 36); do
            lb_ip="$(kubectl -n "${NAMESPACE}" get svc tb-router-lb -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
            if [[ -n "${lb_ip}" ]]; then
                echo "tb-router-lb external IP ready: ${lb_ip}"
                break
            fi
            sleep 5
        done
        if [[ -z "${lb_ip}" ]]; then
            echo "Timed out waiting for tb-router-lb external IP." >&2
            kubectl -n "${NAMESPACE}" get pods,hpa,svc
            exit 1
        fi

        echo "=== 7. Cluster status ==="
        kubectl -n "${NAMESPACE}" get pods,hpa,svc
        ;;
    status)
        kubectl -n "${NAMESPACE}" get pods,hpa,svc
        ;;
    destroy)
        kubectl delete -f "${K8S_DIR}/07-pg-backup-cronjob.yaml" --ignore-not-found
        kubectl delete -f "${K8S_DIR}/06-ingress-lb.yaml" --ignore-not-found
        kubectl delete -f "${K8S_DIR}/05-hpa.yaml" --ignore-not-found
        kubectl delete -f "${K8S_DIR}/04-tb-microservices.yaml" --ignore-not-found
        kubectl delete -f "${K8S_DIR}/03-tb-node.yaml" --ignore-not-found
        kubectl delete -f "${K8S_DIR}/02-tb-db-setup-job.yaml" --ignore-not-found
        kubectl delete -f "${K8S_DIR}/01-thirdparty.yaml" --ignore-not-found
        kubectl delete namespace "${NAMESPACE}" --ignore-not-found
        ;;
    *)
        echo "Usage: $0 [deploy|status|destroy]" >&2
        exit 1
        ;;
esac
