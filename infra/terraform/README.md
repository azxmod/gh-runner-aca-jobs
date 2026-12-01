# Terraform deployment

Deploys the resources and job definition described in [docs/architecture.md](../../docs/architecture.md):
Log Analytics workspace (or existing), user-assigned identity (or existing), role assignments,
a workload-profiles Container Apps environment and the event-driven Container Apps job.

## Prerequisites

- Terraform >= 1.6, Azure CLI logged in (`az login`) or `ARM_*` environment variables.
- Created beforehand (see `scripts/`): container registry (`create-acr.sh`), RBAC-enabled Key Vault
  (`create-keyvault.sh`) with the secret uploaded (`store-secret.sh`), and a GitHub App
  (`create-github-app.sh`) or a PAT.
- A storage account + container for the Terraform state (`azurerm` backend, see `backend.hcl.example`).
  Your identity needs `Storage Blob Data Contributor` on it (Entra ID auth, `use_azuread_auth = true`).
- To assign roles (`assign_roles = true`): `Owner` / `User Access Administrator` / `Role Based Access
  Control Administrator` on the registry and the vault. Otherwise set `assign_roles = false` and have
  someone grant the identity `AcrPull` and `Key Vault Secrets User`.

## Usage (two-stage apply)

The job can only be created once the image exists in the registry, so the first apply skips it:

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars   # edit; same values as config.env
cp backend.hcl.example backend.hcl             # edit; remote state location
terraform init -backend-config=backend.hcl

# 1) Infrastructure: resource group, workspace, identity, role assignments, environment
terraform apply -var deploy_job=false

# 2) Build and push the runner image
../../scripts/build-image.sh

# 3) The job
terraform apply
```

Variables map 1:1 to `config.env` (`UPPER_SNAKE` -> `lower_snake`, e.g. `LOG_ANALYTICS_WORKSPACE_ID` ->
`log_analytics_workspace_id`), except `AZ_SUBSCRIPTION_ID` -> `subscription_id`.
`GITHUB_APP_INSTALLATION_ID` is required for `auth_mode = "app"` (Terraform does not look it up), and
`GITHUB_APP_PRIVATE_KEY_FILE` is not used. Terraform-only: `create_resource_group`, `deploy_job`, `tags`.

When `assign_roles = true`, a `time_sleep` waits 90 s after the role assignments are created, because
RBAC propagation can lag and the job creation resolves the image pull and Key Vault reference
immediately.

### State contains no secrets

The job references the Key Vault secret by its versionless URL and reads it with the managed identity at
runtime; the private key / PAT is never passed to Terraform and never appears in state or plans. Rotating
the secret in Key Vault needs no re-apply. (State still contains resource IDs and names - store it in a
protected remote backend as usual.)

## GitHub App via Terraform

The `integrations/github` provider **cannot create a GitHub App** - there is no resource for it (App
creation requires the manifest flow / web UI). Create and install the App with
`scripts/create-github-app.sh`.

What Terraform *can* do is manage which repositories an existing installation may access. An optional,
separate example lives in [github-app-installation/](github-app-installation/) and uses
`github_app_installation_repositories` (`installation_id`, `selected_repositories`). It is authoritative
(unlisted repos are removed) and requires the installation to use "Only select repositories":

```bash
cd infra/terraform/github-app-installation
export GITHUB_TOKEN=...          # org owner/admin token, not the runner's credentials
cp terraform.tfvars.example terraform.tfvars
terraform init && terraform apply
```
