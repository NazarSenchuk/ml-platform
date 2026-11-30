
-  We should pass plaftform repo credentials if it private as well to argocd t
- Split AppSet of MLProject from root application.(review after testing)
- User should be able to use dockerhub credentials to pull required images
- Define rules of enviroment variables by project. Pipelines should use common env variables like url and credentials to mlflow.
- Review additional featuresz of DVS
- Review authentication to mlflow by project ,because now any project have access to * scopes in mlflow.
- Review authetication by projects to s3 bucket in kubeserver(using service accounts )

