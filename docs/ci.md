# CI pipelines

| Workflow | Trigger | What it does |
|---|---|---|
| `.github/workflows/ci.yml` | PRs, pushes to `main` | Runs shellcheck, lints the Dockerfile with hadolint, builds the image without pushing, lints Bicep and checks the compiled ARM template is up to date, runs `terraform fmt` and `validate` |
| `.github/workflows/build-image.yml` | pushes to `main` touching `runner/`, manual | Builds `runner/Dockerfile` and pushes it to your ACR |
| `.github/workflows/release.yml` | tags `v*` | Runs CI, builds the `builder` binaries and publishes a GitHub release ([releasing.md](releasing.md)) |
| `.github/workflows/build-images.yml` | called from instance repos | Reusable: builds (and pushes) custom images ([custom-images.md](custom-images.md)) |
| `.github/workflows/update-images.yml` | called from instance repos | Reusable: re-resolves tool versions and opens a PR |
| `.github/dependabot.yml` | weekly | Bumps the base runner image, Actions versions and Terraform providers |

## Set up the image build pipeline (OIDC, no secrets)

1. **Create an Entra app registration** (or a user-assigned identity) for the pipeline, and grant it **AcrPush** on the registry:
   ```bash
   APP_ID=$(az ad app create --display-name gh-runner-image-ci --query appId -o tsv)
   az ad sp create --id "$APP_ID"
   az role assignment create --assignee "$APP_ID" --role AcrPush \
     --scope "$(az acr show -n <acr> --query id -o tsv)"
   ```
2. **Add a federated credential** for this repository's `main` branch:
   ```bash
   az ad app federated-credential create --id "$APP_ID" --parameters '{
     "name": "github-main",
     "issuer": "https://token.actions.githubusercontent.com",
     "subject": "repo:<owner>/<repo>:ref:refs/heads/main",
     "audiences": ["api://AzureADTokenExchange"]
   }'
   ```
3. **Set the repository variables** (*Settings → Secrets and variables → Actions → Variables*):

   | Variable | Value |
   |---|---|
   | `AZURE_CLIENT_ID` | `$APP_ID` |
   | `AZURE_TENANT_ID` | `az account show --query tenantId -o tsv` |
   | `AZURE_SUBSCRIPTION_ID` | subscription of the ACR |
   | `ACR_NAME` | registry name |
   | `IMAGE_REPOSITORY` | optional, default `github-actions-runner` |
   | `ACR_LOGIN_SERVER` | optional, only if it isn't `<ACR_NAME>.azurecr.io` |

Until `ACR_NAME` is set, the build job is skipped.

Each run pushes three tags: `<runner-version>`, `<runner-version>-<short-sha>` (immutable, recommended for `IMAGE_TAG`) and `latest`.
To roll out a new image, set `IMAGE_TAG` and redeploy.
