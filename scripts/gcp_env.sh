#!/usr/bin/env bash
# Resolve Google Cloud project, region, zone, VM, bucket, and web URL settings.
# Prefers explicit environment variables, then Terraform state outputs, then
# local terraform/terraform.tfvars, and finally safe project defaults.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${ROOT_DIR}/terraform"

validate_gcp_token() {
  local name="$1"
  local value="$2"
  local pattern="$3"
  if [[ -z "$value" || ! "$value" =~ $pattern ]]; then
    echo "Invalid or missing value for ${name}: ${value}" >&2
    return 1
  fi
}

tf_output_raw() {
  local key="$1"
  local val=""
  if [[ -f "${TF_DIR}/terraform.tfstate" ]] && command -v pixi >/dev/null 2>&1; then
    if val="$(pixi run --locked terraform -chdir="$TF_DIR" output -raw "$key" 2>/dev/null)"; then
      if [[ -n "$val" && "$val" != *"Warning:"* && "$val" != *$'\n'* ]]; then
        printf '%s' "$val"
        return 0
      fi
    fi
  fi
  return 1
}

tfvars_value() {
  local key="$1"
  local tfvars_file="${TF_DIR}/terraform.tfvars"
  if [[ -f "$tfvars_file" ]]; then
    awk -F'=' -v k="$key" '
      $0 !~ /^[[:space:]]*#/ && $1 ~ "^[[:space:]]*" k "[[:space:]]*$" {
        val = $2
        sub(/^[[:space:]]*"/, "", val)
        sub(/"[[:space:]]*$/, "", val)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
        print val
        exit
      }
    ' "$tfvars_file"
  fi
}

resolve_gcp_env() {
  PROJECT_ID="${GCP_PROJECT_ID:-}"
  if [[ -z "$PROJECT_ID" ]]; then
    PROJECT_ID="$(tf_output_raw project_id || true)"
  fi
  if [[ -z "$PROJECT_ID" ]]; then
    PROJECT_ID="$(tfvars_value project_id)"
  fi
  if [[ -z "$PROJECT_ID" ]] && command -v gcloud >/dev/null 2>&1; then
    PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)"
  fi

  REGION="${GCP_REGION:-}"
  if [[ -z "$REGION" ]]; then
    REGION="$(tf_output_raw region || true)"
  fi
  if [[ -z "$REGION" ]]; then
    REGION="$(tfvars_value region)"
  fi
  REGION="${REGION:-asia-southeast1}"

  ZONE="${GCP_ZONE:-}"
  if [[ -z "$ZONE" ]]; then
    ZONE="$(tf_output_raw zone || true)"
  fi
  if [[ -z "$ZONE" ]]; then
    ZONE="$(tfvars_value zone)"
  fi
  ZONE="${ZONE:-asia-southeast1-b}"

  VM_NAME="${GCP_VM_NAME:-}"
  if [[ -z "$VM_NAME" ]]; then
    VM_NAME="$(tf_output_raw vm_name || true)"
  fi
  VM_NAME="${VM_NAME:-sda-iot-vm}"

  BACKUP_BUCKET="${BACKUP_BUCKET:-}"
  if [[ -z "$BACKUP_BUCKET" ]]; then
    BACKUP_BUCKET="$(tf_output_raw backup_bucket || true)"
  fi
  if [[ -z "$BACKUP_BUCKET" && -n "$PROJECT_ID" ]]; then
    BACKUP_BUCKET="${PROJECT_ID}-sda-iot-backups"
  fi

  CLOUD_TB_URL="${TB_BASE_URL:-}"
  if [[ -z "$CLOUD_TB_URL" ]]; then
    CLOUD_TB_URL="$(tf_output_raw web_endpoint || true)"
  fi
  if [[ -z "$CLOUD_TB_URL" ]]; then
    local domain
    domain="$(tfvars_value domain_name)"
    if [[ -n "$domain" ]]; then
      CLOUD_TB_URL="https://${domain}"
    fi
  fi
  CLOUD_TB_URL="${CLOUD_TB_URL:-https://iot.jirakornsukmee.com}"
  CLOUD_TB_URL="${CLOUD_TB_URL%/}"

  validate_gcp_token "project_id" "$PROJECT_ID" '^[a-z][a-z0-9-]{4,28}[a-z0-9]$'
  validate_gcp_token "region" "$REGION" '^[a-z0-9-]+$'
  validate_gcp_token "zone" "$ZONE" '^[a-z0-9-]+$'
  validate_gcp_token "vm_name" "$VM_NAME" '^[a-z0-9-]+$'
  validate_gcp_token "backup_bucket" "$BACKUP_BUCKET" '^[a-z0-9][a-z0-9._-]{1,61}[a-z0-9]$'
  validate_gcp_token "TB_BASE_URL" "$CLOUD_TB_URL" '^https?://[A-Za-z0-9._:-]+$'
}
