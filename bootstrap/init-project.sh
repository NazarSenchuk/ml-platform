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
if [[ ! $name =~ $label || ! $owner =~ $label || ${#name} -gt 54 || ${#owner} -gt 60 ]]; then
  echo 'Use lowercase names starting with a letter, with digits or internal hyphens. Maximum lengths: project 54, owner 60.' >&2
  exit 2
fi

root=${PROJECTS_PATH:-projects}
project="$root/$name"
platform_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
chart="$platform_dir/charts/ml-project"
chart_version=$(awk '$1 == "version:" {print $2}' "$chart/Chart.yaml")
mkdir -p -- "$root"
# Reserve the directory before writing any files.
mkdir -- "$project"
trap 'rm -rf -- "$project"' EXIT
mkdir -- "$project/charts" "$project/templates"
cp -R -- "$chart" "$project/charts/ml-project"
cat > "$project/Chart.yaml" <<EOF
apiVersion: v2
name: "$name"
version: 0.1.0
dependencies:
  - name: ml-project
    version: "$chart_version"
EOF

cat > "$project/project.yaml" <<EOF
metadata:
  name: "$name"
  owner: "$owner"

ml-project:
  name: "$name"
EOF

cat > "$project/templates/compiled-pipeline.yaml" <<'EOF'
{{ .Files.Get "pipeline.yaml" }}
EOF

mv -- "$pipeline" "$project/pipeline.py"
trap - EXIT
echo "Created $project. Commit the entire project directory."
