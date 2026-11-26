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
mkdir -p -- "$root"
# Reserve the directory before writing any files.
mkdir -- "$project"
cat > "$project/project.yaml" <<EOF
metadata:
  name: "$name"
  owner: "$owner"
EOF

cp -- "$pipeline" "$project/pipeline.py"
echo "Created $project. Commit project.yaml and pipeline.py."
