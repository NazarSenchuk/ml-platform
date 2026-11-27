# ML Platform

Install Argo CD, MLflow, KServe, and Kubeflow Pipelines on your Kubernetes cluster. Argo CD reads the infrastructure from this repository and pipeline manifests from your projects repository.

## Install

You need Helm, kubectl, Python 3, and access to an S3 bucket. Point kubectl at the target cluster with an account that can install cluster resources. Download the two bootstrap files:

```sh
base=https://raw.githubusercontent.com/NazarSenchuk/ml-platform/main/bootstrap
mkdir -p bootstrap
curl -fsSL "$base/install.sh" -o bootstrap/install.sh
curl -fsSL "$base/root-application.yaml.tmpl" -o bootstrap/root-application.yaml.tmpl
```

Run `bash bootstrap/install.sh`. Press Enter to accept a displayed default or enter your own value. The installer prompts for the revisions, projects repository and path, Argo CD namespace, platform mode, storage class, domain, ingress class, bucket, and S3 credentials.

The platform repository defaults to the checkout’s Git origin, or the upstream HTTPS URL for a standalone download. Set `REPO_URL` to override it. Argo CD needs read access using the selected URL, including credentials for SSH remotes.

For unattended installs, set `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` and supply any configuration overrides through the environment. With noninteractive stdin, omitted settings use their defaults. The installer writes the resolved manifest to `bootstrap/root-application.yaml` and applies that file.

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
