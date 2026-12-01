# ML Platform

Install Argo CD, MLflow, KServe, and Kubeflow Pipelines on your Kubernetes cluster. Argo CD reads the infrastructure from this repository and pipeline manifests from your projects repository.

## Install

You need Bash, Helm, kubectl, `envsubst` (GNU gettext), and access to an S3 bucket. Point kubectl at the target cluster with an account that can install cluster resources. Download the bootstrap files:

```sh
base=https://raw.githubusercontent.com/NazarSenchuk/ml-platform/main/bootstrap
mkdir -p bootstrap
curl -fsSL "$base/install.sh" -o bootstrap/install.sh
curl -fsSL "$base/root-application.yaml.tmpl" -o bootstrap/root-application.yaml.tmpl
curl -fsSL "$base/projects-appset.yaml.tmpl" -o bootstrap/projects-appset.yaml.tmpl
```

Run `bash bootstrap/install.sh`. Press Enter to accept a displayed default or enter your own value. The installer prompts for the revisions, projects repository and path, Argo CD namespace, platform mode, storage class, domain, ingress class, bucket, and S3 credentials.

The platform repository defaults to the checkout’s Git origin, or the upstream HTTPS URL for a standalone download. Set `REPO_URL` to override it. Argo CD needs read access using the selected URL, including credentials for SSH remotes.

For a private projects repository, grant the SSH key read access by registering its public key with the Git host. At the projects repository prompt, enter the SSH clone URL (for example, `git@github.com:your-org/ml-projects.git`), then enter the path to the matching private key. The installer creates or updates the `ml-platform-projects-repo` Secret in the selected Argo CD namespace before applying the ApplicationSet. For unattended installs, set `PROJECTS_REPO_URL` and `GITOPS_SSH_KEY_PATH`. Leave the key path empty for a public repository or one with credentials already configured in Argo CD.

For unattended installs, set `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` and supply any configuration overrides through the environment. With noninteractive stdin, omitted settings use their defaults. The installer writes and applies `bootstrap/root-application.yaml` and `bootstrap/projects-appset.yaml`.

The installer configures Argo CD at `https://argocd.<PLATFORM_DOMAIN_NAME>` using `PLATFORM_INGRESS_CLASS_NAME`. Point that hostname at your ingress controller and provide its TLS certificate in the `argocd-server-tls` Secret in the Argo CD namespace.

Check sync and health with `kubectl -n argocd get applications`.

## Add a pipeline

From your projects repository, run the init script from a checkout of `ml-platform`:

```sh
/path/to/ml-platform/bootstrap/init-project.sh churn analytics ./training/pipeline.py
```

The script moves the supplied Python file to `projects/churn/pipeline.py` and creates a Helm chart:

```text
projects/churn/
├── Chart.yaml                        # Declares the ml-project dependency
├── charts/ml-project/                # Dependency from the platform checkout
├── project.yaml                      # Project metadata and Helm values
├── pipeline.py
└── templates/compiled-pipeline.yaml  # Includes the compiled pipeline verbatim
```

Commit the entire directory. For a separate projects repository, install or update
[the compile workflow](.github/workflows/compile-projects.yaml) in its `.github/workflows/` directory.
The workflow runs
`python pipeline.py --output pipeline.yaml` from the project directory and commits the
result. The script must produce Kubernetes manifests, such as Kubeflow `Pipeline` and
`PipelineVersion` resources. Argo CD discovers the chart through `project.yaml`, uses
that file for values, and syncs the chart into `ml-<owner>`.

Set `PROJECTS_PATH` or `PROJECTS_REVISION` during installation to use a different directory or branch (defaults: `projects` and `main` when using the default platform revision).

### Training environment

The `ml-project` chart creates a shared `training-env` ConfigMap per training namespace. New Kubeflow Pipelines v2 pods in that namespace automatically load it into their regular containers. Existing container environment settings take precedence. This uses the Kubernetes 1.36+ mutating admission policy API.

The defaults are `MLFLOW_TRACKING_URI=http://ml-platform-mlflow.mlflow.svc` and `MLFLOW_EXPERIMENT_NAME` set to the project name. Add variables or override defaults under `ml-project` in `project.yaml`:

```yaml
ml-project:
  name: churn
  training:
    env:
      MLFLOW_EXPERIMENT_NAME: churn-baseline
      NUM_WORKERS: "4"
```

Install the shared environment once per namespace. Use Kubernetes Secrets for credentials.
