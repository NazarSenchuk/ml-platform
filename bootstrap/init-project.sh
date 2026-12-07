#!/usr/bin/env bash
set -euo pipefail

if (( $# > 3 )); then
  echo "Usage: $0 [PROJECT_NAME [OWNER [PIPELINE_FILE]]]" >&2
  exit 2
fi

name=${1:-}
owner=${2:-}
if [[ -z $name ]]; then read -r -p 'Project name: ' name; fi
if [[ -z $owner ]]; then read -r -p 'Owner (team name): ' owner; fi

pipeline=${3:-}
if [[ -z $pipeline ]]; then read -r -p 'Path to pipeline.py: ' pipeline; fi
if [[ ! -f $pipeline || ! -r $pipeline ]]; then
  echo "Cannot read pipeline file: $pipeline" >&2
  exit 2
fi

label='^[a-z]([a-z0-9-]*[a-z0-9])?$'
if [[ ! $name =~ $label || ! $owner =~ $label || ${#name} -gt 54 || ${#owner} -gt 63 ]]; then
  echo 'Use lowercase names starting with a letter, with digits or internal hyphens. Maximum lengths: project 54, owner 63.' >&2
  exit 2
fi

root=${PROJECTS_PATH:-projects}
project="$root/$name"
chart_repo=${ML_PROJECT_CHART_REPOSITORY:-https://nazarsenchuk.github.io/helm-charts}
chart=(ml-project --repo "$chart_repo")
if [[ $chart_repo == oci://* ]]; then
  chart=("${chart_repo%/}/ml-project")
fi
chart_version=${ML_PROJECT_CHART_VERSION:-$(helm show chart "${chart[@]}" | awk '/^version:/ {print $2}')}

# Environment overrides also allow unattended project initialization.
prompt() {
  local key=$1 label=$2 default=$3 answer=''
  if [[ -z ${!key:-} ]]; then
    if [[ -t 0 ]]; then IFS= read -r -p "$label: " answer; fi
    printf -v "$key" '%s' "${answer:-$default}"
  fi
  if [[ ${!key} == *[[:cntrl:]]* ]]; then
    echo "$key must be a single line without control characters." >&2
    exit 2
  fi
}

namespace="ml-$name"
prompt ML_PROJECT_RUNTIME 'KServe runtime [mlserver]' mlserver
prompt ML_PROJECT_FRAMEWORK 'Model framework [sklearn]' sklearn
prompt ML_PROJECT_MODEL_URI 'Model storage URI (e.g. s3://bucket/model, Enter to defer serving)' ''
prompt ML_PROJECT_DOCKER_CONFIG "Docker config.json path for private pipeline images in $namespace (Enter for public images)" ''
prompt ML_PROJECT_CPU_REQUEST 'Default CPU request per container [100m]' 100m
prompt ML_PROJECT_MEMORY_REQUEST 'Default memory request per container [128Mi]' 128Mi
prompt ML_PROJECT_CPU_LIMIT 'Default CPU limit per container [2]' 2
prompt ML_PROJECT_MEMORY_LIMIT 'Default memory limit per container [4Gi]' 4Gi
prompt ML_PROJECT_GPU_LIMIT "Total NVIDIA GPUs available in $namespace [0]" 0
if [[ ! $ML_PROJECT_GPU_LIMIT =~ ^(0|[1-9][0-9]*)$ ]]; then
  echo 'The project GPU limit must be a non-negative whole number.' >&2
  exit 2
fi

if [[ -n $ML_PROJECT_DOCKER_CONFIG ]]; then
  if [[ $ML_PROJECT_DOCKER_CONFIG == '~/'* ]]; then
    ML_PROJECT_DOCKER_CONFIG="$HOME/${ML_PROJECT_DOCKER_CONFIG:2}"
  fi
  if [[ ! -f $ML_PROJECT_DOCKER_CONFIG || ! -r $ML_PROJECT_DOCKER_CONFIG ]]; then
    echo 'Supply a readable Docker config.json file for the private registry.' >&2
    exit 2
  fi
  command -v jq >/dev/null || { echo 'Private registry setup requires jq.' >&2; exit 1; }
  if ! jq -es 'def filled: type == "string" and length > 0;
      length == 1 and (.[0].auths | type == "object" and
        any(.[]; (.auth | filled) or ((.username | filled) and (.password | filled))))' \
      "$ML_PROJECT_DOCKER_CONFIG" >/dev/null 2>&1; then
    echo 'Supply Docker config.json with inline registry credentials under auths. Kubernetes cannot use a local Docker credential helper.' >&2
    exit 2
  fi
fi

if [[ -t 0 && -z ${ML_PROJECT_TRAINING_ENV+x} ]]; then
  echo 'Training environment variables are stored in Git and a ConfigMap. Enter non-secret KEY=VALUE pairs.'
  while IFS= read -r -p 'Training variable (Enter to finish): ' entry && [[ -n $entry ]]; do
    ML_PROJECT_TRAINING_ENV+="$entry"$'\n'
  done
fi

# Quote YAML strings so values such as "false", "#tag", and apostrophes survive Helm parsing.
yaml_string() {
  printf "'%s'" "${1//\'/\'\'}"
}

mkdir -p -- "$root"
# Reserve the directory before writing any files.
mkdir -- "$project"
trap 'rm -rf -- "$project"' EXIT
mkdir -- "$project/templates"
cat > "$project/Chart.yaml" <<EOF
apiVersion: v2
name: "$name"
version: 0.1.0
dependencies:
  - name: ml-project
    version: "$chart_version"
    repository: "$chart_repo"
EOF

cat > "$project/project.yaml" <<EOF
metadata:
  name: "$name"
  owner: "$owner"

ml-project:
  name: "$name"
  serving:
    runtime: $(yaml_string "$ML_PROJECT_RUNTIME")
    framework: $(yaml_string "$ML_PROJECT_FRAMEWORK")
EOF
if [[ -n $ML_PROJECT_MODEL_URI ]]; then
  printf '    model:\n      storageUri: %s\n' "$(yaml_string "$ML_PROJECT_MODEL_URI")" >> "$project/project.yaml"
fi
cat >> "$project/project.yaml" <<EOF
  training:
    imagePullSecret: $(yaml_string "${ML_PROJECT_DOCKER_CONFIG:+image-pull-secret}")
    resources:
      requests:
        cpu: $(yaml_string "$ML_PROJECT_CPU_REQUEST")
        memory: $(yaml_string "$ML_PROJECT_MEMORY_REQUEST")
      limits:
        cpu: $(yaml_string "$ML_PROJECT_CPU_LIMIT")
        memory: $(yaml_string "$ML_PROJECT_MEMORY_LIMIT")
      gpu: $ML_PROJECT_GPU_LIMIT
EOF

if [[ -n ${ML_PROJECT_TRAINING_ENV:-} ]]; then
  {
    env_keys=' '
    printf '    env:\n'
    while IFS= read -r entry; do
      [[ -n $entry ]] || continue
      if [[ ! $entry =~ ^[A-Za-z_][A-Za-z0-9_]*= || $entry == *[[:cntrl:]]* ]]; then
        echo 'Each training variable must be a KEY=VALUE pair, for example NUM_WORKERS=4.' >&2
        exit 2
      fi
      key=${entry%%=*}
      if [[ $env_keys == *" $key "* ]]; then
        echo "Duplicate training variable: $key" >&2
        exit 2
      fi
      env_keys+="$key "
      printf '      %s: %s\n' "$(yaml_string "$key")" "$(yaml_string "${entry#*=}")"
    done <<< "$ML_PROJECT_TRAINING_ENV"
  } >> "$project/project.yaml"
fi

cat > "$project/templates/compiled-pipeline.yaml" <<'EOF'
{{ .Files.Get "pipeline.yaml" }}
EOF

if [[ -n $ML_PROJECT_DOCKER_CONFIG ]]; then
  kubectl create namespace "$namespace" --dry-run=client -o yaml |
    kubectl apply --server-side --field-manager=ml-project-init -f -
  kubectl create secret docker-registry image-pull-secret --namespace "$namespace" \
    --from-file=".dockerconfigjson=$ML_PROJECT_DOCKER_CONFIG" --dry-run=client -o yaml |
    kubectl apply --server-side --field-manager=ml-project-init -f - 2>/dev/null || {
      echo "Could not apply $namespace/image-pull-secret. Check the active kubectl context and Secret write permissions." >&2
      exit 1
    }
fi

workflow_dir=.github/workflows
workflow="$workflow_dir/compile-projects.yaml"
if [[ ! -f $workflow ]]; then
  platform_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
  mkdir -p -- "$workflow_dir"
  cp -n -- "$platform_dir/$workflow" "$workflow_dir/"
  echo "Commit $workflow with the project."
fi

mv -- "$pipeline" "$project/pipeline.py"
trap - EXIT
echo "Created $project. Commit the entire project directory."
