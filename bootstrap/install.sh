#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
projects_default=${REPO_URL:-}
if [[ -z ${PROJECTS_REPO_URL:-} && -z $projects_default && -e "$ROOT_DIR/.git" ]] && command -v git >/dev/null; then
  projects_default=$(git -C "$ROOT_DIR" remote get-url origin 2>/dev/null) || projects_default=""
fi
REPO_URL=${REPO_URL:-https://github.com/NazarSenchuk/ml-platform.git}

manifest_keys=(REPO_URL)
input() {
  local key=$1 label=$2 default=$3 answer=""
  manifest_keys+=("$key")
  if [[ -z ${!key:-} ]]; then
    if [[ -t 0 ]]; then
      read -r -p "$label [$default]: " answer
    fi
    printf -v "$key" '%s' "${answer:-$default}"
  fi
}

input REVISION "Platform revision" main
input PROJECTS_REPO_URL "Projects repository URL (use its SSH clone URL for a deploy key)" "${projects_default:-$REPO_URL}"
GITOPS_SSH_KEY_PATH=${GITOPS_SSH_KEY_PATH:-}
if [[ -z $GITOPS_SSH_KEY_PATH && -t 0 ]]; then
  read -r -p "Path to the projects repository SSH private key (Enter to skip): " GITOPS_SSH_KEY_PATH
fi
if [[ -n $GITOPS_SSH_KEY_PATH ]]; then
  # Accept ssh:// URLs and Git's SCP-style host:path syntax.
  if [[ $PROJECTS_REPO_URL != ssh://* && ( $PROJECTS_REPO_URL == *://* || ! $PROJECTS_REPO_URL =~ ^[^/:]+:.+ ) ]]; then
    echo "Set PROJECTS_REPO_URL to the SSH clone URL when using a private key." >&2
    exit 1
  fi
  if [[ $GITOPS_SSH_KEY_PATH == "~/"* ]]; then
    GITOPS_SSH_KEY_PATH="$HOME/${GITOPS_SSH_KEY_PATH:2}"
  fi
  if [[ ! -f $GITOPS_SSH_KEY_PATH || ! -r $GITOPS_SSH_KEY_PATH || ! -s $GITOPS_SSH_KEY_PATH ]]; then
    echo "The projects repository SSH private key must be a readable, nonempty file." >&2
    exit 1
  fi
fi
input PROJECTS_REVISION "Projects revision" "$REVISION"
input PROJECTS_PATH "Projects directory" projects
input ARGOCD_NAMESPACE "Argo CD namespace" argocd
input PLATFORM_MODE "Platform mode (minimal/medium/high)" minimal
input PLATFORM_STORAGE_CLASS "Storage class" g2
input PLATFORM_DOMAIN_NAME "Domain name" example.com
input PLATFORM_INGRESS_CLASS_NAME "Ingress class" traefik
input PLATFORM_BUCKET_NAME "S3 bucket name" bucket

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

root_manifest="$ROOT_DIR/bootstrap/root-application.yaml"
projects_manifest="$ROOT_DIR/bootstrap/projects-appset.yaml"
PROJECTS_FILE_PATTERN="${PROJECTS_PATH%/}/*/project.yaml"
manifest_keys+=(PROJECTS_FILE_PATTERN)

step() {
  stage=$1
  printf '%s...\n' "$stage"
}
exec 3>&2
trap 'printf "Bootstrap failed during step: %s (exit %s).\n" "$stage" "$?" >&3' ERR
step "Generate bootstrap manifests"
(
  # envsubst copies values literally into the templates' single-quoted YAML strings.
  for key in "${manifest_keys[@]}"; do
    value=${!key}
    if [[ $value == *$'\n'* || $value == *$'\r'* ]]; then
      echo "$key must be a single line." >&2
      exit 1
    fi
    export "$key=${value//\'/\'\'}"
  done
  for manifest in "$root_manifest" "$projects_manifest"; do
    tmp=$(mktemp "${manifest}.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    envsubst < "${manifest}.tmpl" > "$tmp"
    mv -- "$tmp" "$manifest"
  done
)

step "Install Argo CD"
{
  helm repo add argo https://argoproj.github.io/argo-helm
  helm repo update
  helm upgrade --install argocd argo/argo-cd \
    --namespace "$ARGOCD_NAMESPACE" --create-namespace \
    --set-string "global.domain=argocd.${PLATFORM_DOMAIN_NAME}" \
    --set server.ingress.enabled=true \
    --set-string "server.ingress.ingressClassName=${PLATFORM_INGRESS_CLASS_NAME}" \
    --set server.ingress.tls=true \
    --set 'configs.params.server\.insecure=true'
} >/dev/null 2>&1
step "Wait for Argo CD"
kubectl rollout status deployment/argocd-server -n "$ARGOCD_NAMESPACE" --timeout=5m >/dev/null 2>&1

if [[ -n $GITOPS_SSH_KEY_PATH ]]; then
  step "Configure Argo CD access to the projects repository"
  kubectl create secret generic ml-platform-projects-repo --namespace "$ARGOCD_NAMESPACE" \
    --from-literal=type=git --from-literal="url=$PROJECTS_REPO_URL" \
    --from-file="sshPrivateKey=$GITOPS_SSH_KEY_PATH" --dry-run=client -o yaml | \
    kubectl label --local -f - argocd.argoproj.io/secret-type=repository -o yaml | \
    kubectl apply --server-side --field-manager=ml-platform-bootstrap -f - >/dev/null 2>&1
fi

step "Configure S3 credentials for MLflow and KServe"
{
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
  kubectl create secret generic aws-s3-secret --namespace kserve --type=Opaque \
    --from-env-file="$S3_CREDENTIALS_FILE" --dry-run=client -o yaml | \
    kubectl apply --server-side --field-manager=ml-platform-bootstrap -f -
} >/dev/null 2>&1

step "Apply root application and projects ApplicationSet"
kubectl apply -f "$root_manifest" -f "$projects_manifest" >/dev/null
echo "Bootstrap complete. Argo CD is reconciling ml-platform ($PLATFORM_MODE mode) and ml-projects."
