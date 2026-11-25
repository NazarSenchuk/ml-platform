# ML platform v1

This directory is a clean GitOps foundation for a shared ML platform. It is deliberately separate from the existing churn-model workload under `kubernetes/`.

## Architecture

Argo CD is bootstrapped once, then manages a root application. The root points
to `applications/infrastructure/`, a Helm App-of-Apps chart that generates one Argo CD
`Application` per platform capability. Its `mode` value selects the component
resource profile (`minimal`, `medium`, or `high`).

The v1 initialization creates the namespaces and GitOps ownership boundaries through local Helm charts. Add chart dependencies and component templates to the matching infrastructure directory before enabling a production service. Keep secrets out of this repository and reference them through the cluster secret-management solution.

## Bootstrap

Push this repository first, then run:

```sh
REPO_URL=git@github.com:NazarSenchuk/churn_prediction.git PLATFORM_MODE=medium \
  ./ml-platform/bootstrap/install.sh
```

The script securely prompts for the MLflow S3 access key and secret key. For
non-interactive use, provide `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`
as environment variables. It creates `aws-s3-secret` only in the `mlflow`
namespace, using the key names the MLflow chart expects.

Optional variables: `REVISION` (defaults to `main`) and `ARGOCD_NAMESPACE` (defaults to `argocd`). The script requires `helm`, `kubectl`, and `envsubst`.

The current `platform.md` is empty, so no product-specific assumptions have been encoded here. Populate it before choosing cloud-specific storage, identity, ingress, retention, or observability policies.
