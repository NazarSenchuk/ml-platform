- Create chart for pipeline project.
- using project.yaml as values for chart.
- Review Copier with own UI
- Try Port
- simply with github action
- Review such applicaitonset logic or init applications only by projects and use additional serving environment parameters in project.yaml:
``` pipeline appset
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet
metadata:
  name: ml-projects  
  namespace: argocd

spec:
  goTemplate: true
  goTemplateOptions:
    - missingkey=error

  generators:
    - git:
        repoURL: git@github.com:NazarSenchuk/churn_prediction.git
        revision: main
        files:
          - path: ml-platform/projects/*/project.yaml

  template:
    metadata:
      name: '{{ .metadata.name }}-pipeline'

      labels:
        ml-platform.io/project: '{{ .metadata.name }}'
        ml-platform.io/owner: '{{ .metadata.owner }}'

    spec:
      project: ml-platform

      source:
        repoURL: git@github.com:NazarSenchuk/churn_prediction.git
        targetRevision: main
        path: '{{ .path.path }}/templates'

      destination:
        server: https://kubernetes.default.svc
        namespace: 'ml-{{ .metadata.owner }}'

      syncPolicy:
        automated:
          prune: true
          selfHeal: true

        syncOptions:
          - CreateNamespace=true
```

``` inference appset
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet

metadata:
  name: ml-inference
  namespace: argocd

spec:
  goTemplate: true
  goTemplateOptions:
    - missingkey=error

  generators:
    - matrix:
        generators:
          - git:
              repoURL: git@github.com:NazarSenchuk/churn_prediction.git
              revision: main
              files:
                - path: ml-platform/projects/*/project.yaml

          - list:
              elements:
                - environment: dev
                - environment: staging
                - environment: prod

  template:
    metadata:
      name: '{{ .metadata.name }}-{{ .environment }}'

    spec:
      project: ml-platform

      sources:
        - repoURL: git@github.com:NazarSenchuk/churn_prediction.git
          targetRevision: main
          path: ml-platform/charts/ml-project

          helm:
            valueFiles:
              - '$projects/{{ .path.path }}/project.yaml'
              - '$projects/{{ .path.path }}/environments/{{ .environment }}.yaml'

        - repoURL: git@github.com:NazarSenchuk/churn_prediction.git
          targetRevision: main
          ref: projects

      destination:
        server: https://kubernetes.default.svc
        namespace: 'ml-{{ .metadata.owner }}-{{ .environment }}'

      syncPolicy:
        automated:
          prune: true
          selfHeal: true

        syncOptions:
          - CreateNamespace=true```