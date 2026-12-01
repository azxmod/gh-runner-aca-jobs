# Configuration reference

`config.env` drives the scripts. The Bicep parameters (`infra/bicep/main.bicepparam`) and the Terraform
variables (`infra/terraform/terraform.tfvars.example`) are the same settings in camelCase / snake_case.

Use one file per environment: `CONFIG_FILE=prod.env scripts/deploy.sh`.

## Azure

| Variable | Default | Description |
|---|---|---|
| `AZ_SUBSCRIPTION_ID` | current | Subscription to deploy into |
| `RESOURCE_GROUP` | `rg-gh-runners` | Resource group for the environment and job (created if missing) |
| `LOCATION` | `westeurope` | Azure region |
| `ENVIRONMENT_NAME` | `cae-gh-runners` | Container Apps environment name |
| `JOB_NAME` | `caj-gh-runner` | Container Apps job name |
| `LOG_ANALYTICS_WORKSPACE_ID` | *(empty)* | Resource ID of an **existing** workspace. Empty: a new one named `LOG_ANALYTICS_WORKSPACE_NAME` is created |
| `LOG_ANALYTICS_WORKSPACE_NAME` | `log-gh-runners` | Name of the workspace to create |
| `IDENTITY_ID` | *(empty)* | Resource ID of an **existing** user-assigned identity. Empty: a new one named `IDENTITY_NAME` is created |
| `IDENTITY_NAME` | `id-gh-runners` | Name of the identity to create |
| `ASSIGN_ROLES` | `true` | Grant the identity `AcrPull` on the registry and `Key Vault Secrets User` on the vault. Set `false` if they're pre-assigned |
| `INFRASTRUCTURE_SUBNET_ID` | *(empty)* | Existing subnet for VNet integration. See [networking.md](networking.md) |
| `INTERNAL_ONLY` | `false` | Internal-only environment (needs a subnet) |

## Registry and image

| Variable | Default | Description |
|---|---|---|
| `ACR_NAME` | | Registry name (prerequisite, `scripts/create-acr.sh`) |
| `ACR_RESOURCE_GROUP` | `RESOURCE_GROUP` | Resource group of the registry |
| `IMAGE_REPOSITORY` | `github-actions-runner` | Image repository in the registry |
| `IMAGE_TAG` | runner version | Tag the job runs. The CI pipeline also pushes `<version>-<sha>` and `latest` |

## Key Vault

| Variable | Default | Description |
|---|---|---|
| `KEY_VAULT_NAME` | | RBAC-enabled vault (prerequisite, `scripts/create-keyvault.sh`) |
| `KEY_VAULT_RESOURCE_GROUP` | `RESOURCE_GROUP` | Resource group of the vault |
| `KEY_VAULT_SECRET_NAME` | `github-app-private-key` / `github-pat` | Secret holding the App private key (PEM) or the PAT |

## GitHub

| Variable | Default | Description |
|---|---|---|
| `AUTH_MODE` | `app` | `app` (GitHub App) or `pat` |
| `GITHUB_URL` | `https://github.com` | GHES: `https://ghes.example.com` |
| `GITHUB_API_URL` | `https://api.github.com` | GHES: `https://ghes.example.com/api/v3` |
| `RUNNER_SCOPE` | `repo` | `repo`: runners registered to one repository. `org`: registered to the organization, usable by its repos |
| `GITHUB_OWNER` | | User or organization |
| `GITHUB_REPO` | | Repository name (**repo scope**) |
| `GITHUB_REPOS` | *(empty)* | **Org scope**: comma-separated repos to watch for queued jobs. Empty watches all repos (one API call per repo per poll, so watch rate limits) |
| `RUNNER_LABELS` | *(empty)* | Extra labels, e.g. `aca,linux-large`. `self-hosted,linux,x64` are always present |
| `RUNNER_NO_DEFAULT_LABELS` | `false` | `true`: register only with `RUNNER_LABELS` (specialised image, `runs-on: <label>`). See [using-runners.md](using-runners.md) |
| `RUNNER_GROUP` | *(empty)* | Runner group (org scope; the group must exist) |
| `RUNNER_NAME_PREFIX` | `aca` | Runner names are `<prefix>-<replica name>` |
| `GITHUB_APP_ID` | | App ID (app mode) |
| `GITHUB_APP_INSTALLATION_ID` | *(empty)* | Looked up automatically by `deploy.sh`. **Required for Bicep/Terraform**: get it with `scripts/get-installation-id.sh` |
| `GITHUB_APP_PRIVATE_KEY_FILE` | *(empty)* | Optional local `.pem` for `store-secret.sh`, which deletes the file after a verified upload. Normally empty: the key lives only in Key Vault, and the installation lookup reads it from there |

## Job sizing and scaling

| Variable | Default | Description |
|---|---|---|
| `CPU` / `MEMORY` | `2.0` / `4Gi` | Per runner. Valid Consumption pairs: 0.25/0.5Gi … 4.0/8Gi (memory = 2 × CPU) |
| `REPLICA_TIMEOUT` | `1800` | Seconds. A workflow job running longer is killed, so set it above your longest job |
| `MIN_EXECUTIONS` | `0` | Executions started per poll even with an empty queue. Keep it at 0 |
| `MAX_EXECUTIONS` | `10` | Maximum concurrent runners per poll |
| `POLLING_INTERVAL` | `30` | Seconds between queue checks. Lower is faster to start but uses more API calls |

## Several runner jobs

One runner job per image: Terraform `runners`, Bicep `runners`, or one config file per job for the
scripts. See [using-runners.md](using-runners.md).

## Labels and `runs-on`

The scaler starts a runner only for queued jobs whose labels it can satisfy. With `RUNNER_LABELS="aca"`:

```yaml
runs-on: [self-hosted, aca]
```

Use distinct labels when several runner jobs (for example different sizes) serve the same repo or org.
