#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_URL="${REPO_URL:-https://github.com/NazarSenchuk/churn_prediction.git}"
REVISION="${REVISION:-main}"
PROJECTS_REPO_URL="${PROJECTS_REPO_URL:-$REPO_URL}"
PROJECTS_REVISION="${PROJECTS_REVISION:-$REVISION}"
PROJECTS_PATH="${PROJECTS_PATH:-ml-platform/projects}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
PLATFORM_MODE="${PLATFORM_MODE:-minimal}"
PLATFORM_STORAGE_CLASS="${PLATFORM_STORAGE_CLASS:-g2}"
PLATFORM_DOMAIN_NAME="${PLATFORM_DOMAIN_NAME:-example.com}"
PLATFORM_INGRESS_CLASS_NAME="${PLATFORM_INGRESS_CLASS_NAME:-traefik}"
PLATFORM_BUCKET_NAME="${PLATFORM_BUCKET_NAME:-bucket}"

if [[ -z "$REPO_URL" ]]; then
  echo "Set REPO_URL to the Git repository Argo CD should reconcile." >&2
  exit 1
fi

case "$PLATFORM_MODE" in
  minimal|medium|high) ;;
  *) echo "PLATFORM_MODE must be minimal, medium, or high." >&2; exit 1 ;;
esac

for value_name in PLATFORM_STORAGE_CLASS PLATFORM_DOMAIN_NAME PLATFORM_INGRESS_CLASS_NAME PLATFORM_BUCKET_NAME; do
  if [[ -z "${!value_name}" ]]; then
    echo "$value_name must not be empty." >&2
    exit 1
  fi
done

for command in helm kubectl envsubst; do
  command -v "$command" >/dev/null || { echo "Missing required command: $command" >&2; exit 1; }
done

if [[ -z "${AWS_ACCESS_KEY_ID:-}" || -z "${AWS_SECRET_ACCESS_KEY:-}" ]]; then
  if [[ ! -t 0 ]]; then
    echo "Set AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY for a non-interactive bootstrap." >&2
    exit 1
  fi

  echo "Enter the S3 credentials for MLflow and KServe. They will not be displayed or committed."
  if [[ -z "${AWS_ACCESS_KEY_ID:-}" ]]; then
    read -r -s -p "AWS access key ID: " AWS_ACCESS_KEY_ID
    echo
  fi
  if [[ -z "${AWS_SECRET_ACCESS_KEY:-}" ]]; then
    read -r -s -p "AWS secret access key: " AWS_SECRET_ACCESS_KEY
    echo
  fi
fi

if [[ -z "${AWS_ACCESS_KEY_ID:-}" || -z "${AWS_SECRET_ACCESS_KEY:-}" ]]; then
  echo "AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY must not be empty." >&2
  exit 1
fi

S3_CREDENTIALS_FILE="$(mktemp)"
chmod 600 "$S3_CREDENTIALS_FILE"
trap 'rm -f "$S3_CREDENTIALS_FILE"' EXIT
printf 'AWS_ACCESS_KEY_ID=%s\nAWS_SECRET_ACCESS_KEY=%s\n' \
  "$AWS_ACCESS_KEY_ID" "$AWS_SECRET_ACCESS_KEY" > "$S3_CREDENTIALS_FILE"

helm repo add argo https://argoproj.github.io/argo-helm
helm repo update
helm upgrade --install argocd argo/argo-cd \
  --namespace "$ARGOCD_NAMESPACE" --create-namespace \
  --set configs.params.server.insecure=true
kubectl rollout status deployment/argocd-server -n "$ARGOCD_NAMESPACE" --timeout=5m

# MLflow reads these exact key names through artifactRoot.s3.existingSecret.
# Server-side apply avoids writing credentials to kubectl's last-applied annotation.
kubectl create namespace mlflow --dry-run=client -o yaml | \
  kubectl apply --server-side --field-manager=ml-platform-bootstrap -f -
kubectl create secret generic aws-s3-secret --namespace mlflow --type=Opaque \
  --from-env-file="$S3_CREDENTIALS_FILE" --dry-run=client -o yaml | \
  kubectl apply --server-side --field-manager=ml-platform-bootstrap -f -

# KServe workloads in the kserve namespace use this secret via their service account.
kubectl create namespace kserve --dry-run=client -o yaml | \
  kubectl apply --server-side --field-manager=ml-platform-bootstrap -f -
kubectl create secret generic aws-s3-access --namespace kserve --type=Opaque \
  --from-env-file="$S3_CREDENTIALS_FILE" --dry-run=client -o yaml | \
  kubectl apply --server-side --field-manager=ml-platform-bootstrap -f -

export REPO_URL REVISION PROJECTS_REPO_URL PROJECTS_REVISION PROJECTS_PATH ARGOCD_NAMESPACE PLATFORM_MODE PLATFORM_STORAGE_CLASS PLATFORM_DOMAIN_NAME PLATFORM_INGRESS_CLASS_NAME PLATFORM_BUCKET_NAME
envsubst < "$ROOT_DIR/bootstrap/root-application.yaml" | kubectl apply -f -

echo "Bootstrap complete. Argo CD is reconciling ml-platform ($PLATFORM_MODE mode) from $REPO_URL at $REVISION."
