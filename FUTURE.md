- Add resource exclusions to argocd resource.exclusions , to avoid pollution of dashboard: |
      - apiGroups:
          - kyverno.io
        kinds:
          - AdmissionReport
          - BackgroundScanReport
          - ClusterAdmissionReport
          - ClusterBackgroundScanReport
        clusters:
          - '*'

- Review additional featuresz of DVS
- Review authentication to mlflow by project ,because now any project have access to * scopes in mlflow.
- Review authetication by projects to s3 bucket in kubeserver(using service accounts )

