"""Compile each ApplicationSet project's pipeline.py --output FILE from its directory."""

from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

import yaml


def compile_project(descriptor, output):
    project = descriptor.parent
    config = yaml.safe_load(descriptor.read_text())
    metadata = config["metadata"]
    if not all(isinstance(metadata.get(key), str) and metadata[key] for key in ("name", "owner")):
        raise ValueError("metadata.name and metadata.owner must be nonempty strings")

    subprocess.run(
        [sys.executable, "pipeline.py", "--output", str(output)], cwd=project, check=True
    )
    manifest = output.read_bytes()
    resources = list(yaml.safe_load_all(manifest))
    kinds = set()
    for resource in resources:
        if not isinstance(resource, dict) or not str(resource.get("apiVersion", "")).startswith("pipelines.kubeflow.org/"):
            raise ValueError("expected Kubernetes-native KFP manifests")
        kinds.add(resource.get("kind"))
        namespace = resource.get("metadata", {}).get("namespace")
        if namespace and namespace != f"ml-{metadata['owner']}":
            raise ValueError(f"namespace {namespace!r} differs from the ApplicationSet destination")
    if kinds != {"Pipeline", "PipelineVersion"}:
        raise ValueError("expected Pipeline and PipelineVersion resources")


def main():
    descriptors = sorted((Path(__file__).resolve().parents[1] / "projects").glob("*/project.yaml"))
    print(f"Discovered {len(descriptors)} projects", flush=True)
    failed = False
    with TemporaryDirectory() as temp:
        outputs = []
        for index, descriptor in enumerate(descriptors):
            print(descriptor, flush=True)
            output = Path(temp) / f"{index}.yaml"
            try:
                compile_project(descriptor, output)
            except (OSError, ValueError, KeyError, TypeError, yaml.YAMLError, subprocess.CalledProcessError) as error:
                print(f"{descriptor}: {error}", file=sys.stderr)
                failed = True
                continue
            outputs.append((output, descriptor.parent / "templates/pipeline.yaml"))
        if failed:
            return 1
        for output, destination in outputs:
            destination.parent.mkdir(exist_ok=True)
            destination.write_bytes(output.read_bytes())
    return 0


if __name__ == "__main__":
    sys.exit(main())
