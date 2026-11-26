# ML Platform

Install Argo CD, MLflow, KServe, and Kubeflow Pipelines on your Kubernetes cluster. Argo CD reads the infrastructure from this repository and pipeline manifests from your projects repository.

## Install

You need Helm, kubectl, envsubst, and access to an S3 bucket. Point kubectl at the target cluster with an account that can install cluster resources. Download the two bootstrap files:

```sh
base=https://raw.githubusercontent.com/NazarSenchuk/ml-platform/main/bootstrap
mkdir -p bootstrap
curl -fsSL "$base/install.sh" -o bootstrap/install.sh
curl -fsSL "$base/root-application.yaml" -o bootstrap/root-application.yaml
```

Replace the example values with your repository, domain, cluster classes, and existing bucket. The installer prompts for S3 credentials.

```sh
PROJECTS_REPO_URL=https://github.com/your-org/ml-projects.git \
PLATFORM_DOMAIN_NAME=ml.example.org PLATFORM_STORAGE_CLASS=standard \
PLATFORM_INGRESS_CLASS_NAME=nginx PLATFORM_BUCKET_NAME=your-artifacts \
bash bootstrap/install.sh
```

Check sync and health with `kubectl -n argocd get applications`.

## Add a pipeline

From your projects repository, run the init script from a checkout of `ml-platform`:

```sh
/path/to/ml-platform/bootstrap/init-project.sh churn analytics ./training/pipeline.py
```

The script creates `projects/churn/project.yaml` and copies your file to
`projects/churn/pipeline.py`. Omit trailing arguments to enter them at the prompt.
Commit both files. The compile workflow runs `python pipeline.py --output templates/pipeline.yaml`
from the project directory, so your pipeline must accept that option.

Argo CD discovers the project and deploys the compiled pipeline into `ml-<owner>`.

Set `PROJECTS_PATH` or `PROJECTS_REVISION` during installation to use a different directory or branch (defaults: `projects` and `main` when using the default platform revision). For a private projects repository, grant Argo CD read access.
