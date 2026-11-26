# ML platform v1

This directory is a clean GitOps foundation for a shared ML platform. It is deliberately separate from the existing churn-model workload under `kubernetes/`.

## Architecture

Argo CD is bootstrapped once, then manages a root application. The root points
to `applications/infrastructure/`, a Helm App-of-Apps chart that generates one Argo CD
`Application` per platform capability. Its `mode` value selects the component
resource profile (`minimal`, `medium`, or `high`).

The v1 initialization creates the namespaces and GitOps ownership boundaries through local Helm charts. Add chart dependencies and component templates to the matching infrastructure directory before enabling a production service. Keep secrets out of this repository and reference them through the cluster secret-management solution.

## Bootstrap

Once the platform changes are published, cluster administrators can download just
the two bootstrap files. Run this with kubectl configured for the target cluster
and permission to install Argo CD and create namespaces and secrets.

```sh
base=https://raw.githubusercontent.com/NazarSenchuk/churn_prediction/main/ml-platform/bootstrap
mkdir -p bootstrap
curl -fsSL "$base/install.sh" -o bootstrap/install.sh
curl -fsSL "$base/root-application.yaml" -o bootstrap/root-application.yaml
PROJECTS_REPO_URL=https://github.com/your-org/ml-projects.git \
PROJECTS_REVISION=main PROJECTS_PATH=projects \
PLATFORM_DOMAIN_NAME=ml.example.org PLATFORM_STORAGE_CLASS=standard \
PLATFORM_INGRESS_CLASS_NAME=nginx PLATFORM_BUCKET_NAME=your-artifacts \
bash bootstrap/install.sh
```

The root Application reads the platform chart from `REPO_URL` (default
`https://github.com/NazarSenchuk/churn_prediction.git`) at `REVISION`. Argo CD
generates the project ApplicationSet from that chart. The ApplicationSet reads
`<PROJECTS_PATH>/*/project.yaml` from the projects repository and deploys each
sibling `templates/` directory. Project descriptors supply `metadata.name` and
`metadata.owner`. Grant Argo CD read access to any private repositories.
The projects repository must publish its compiled KFP manifests there, for
example using the compile-projects workflow and helper in that repository.

The script securely prompts for S3 credentials used by MLflow and KServe. For
non-interactive use, provide `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`
as environment variables. It creates `aws-s3-secret` in the `mlflow` namespace
and `aws-s3-access` in the `kserve` namespace using those same credentials.
The KServe chart creates the `s3-model-reader` service account in `kserve`; set
`spec.predictor.serviceAccountName` to that name on an InferenceService in the
same namespace and set its `storageUri` to the model artifact’s S3 URI. Other
workload namespaces need their own secret and service account.

Optional variables: `REVISION` (defaults to `main`) and `ARGOCD_NAMESPACE` (defaults to `argocd`). The script requires `helm`, `kubectl`, and `envsubst`.

The current `platform.md` is empty, so no product-specific assumptions have been encoded here. Populate it before choosing cloud-specific storage, identity, ingress, retention, or observability policies.
