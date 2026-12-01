# Bicep / ARM deployment

Deploys the same resources and job definition as the Azure CLI scripts (see [`docs/architecture.md`](../../docs/architecture.md)):
Log Analytics workspace (or existing), user-assigned identity (or existing), role assignments,
Container Apps environment (workload profiles, `Consumption`) and the event-driven Container Apps job
(or several jobs, one per runner image — see [Multiple runner jobs](#multiple-runner-jobs)).

Parameters map 1:1 to [`config.env`](../../config.env) in camelCase (`LOG_ANALYTICS_WORKSPACE_ID` → `logAnalyticsWorkspaceId`, …).
`RESOURCE_GROUP` / `AZ_SUBSCRIPTION_ID` are chosen on the command line; the template is resource-group scoped.

| File | Purpose |
|---|---|
| `main.bicep` | entry point |
| `modules/role-assignments.bicep` | AcrPull / Key Vault Secrets User, deployed into the ACR / Key Vault resource group |
| `modules/runner-job.bicep` | one Container Apps job (KEDA `github-runner` scale rule), deployed once per runner |
| `main.bicepparam` | example parameters |
| `../arm/azuredeploy.json` | compiled ARM template (`az bicep build --file infra/bicep/main.bicep --outfile infra/arm/azuredeploy.json`) |
| `../arm/azuredeploy.parameters.json` | example ARM parameters |

## Prerequisites

- Azure CLI with Bicep (`az bicep install`), logged in to the target subscription.
- Resource group: `az group create -n rg-gh-runners -l westeurope`
- Container registry, RBAC-enabled Key Vault with the GitHub App private key (or PAT) secret,
  and a GitHub App (or PAT) — see `scripts/create-acr.sh`, `scripts/create-keyvault.sh`,
  `scripts/store-secret.sh`, `scripts/create-github-app.sh`.
- With `assignRoles=true` (default) you need permission to create role assignments
  (Owner / User Access Administrator / RBAC Administrator) on the registry and the vault.
- `authMode=app`: `githubAppInstallationId` must be set explicitly (the template cannot look it up).

## Deploy (two stages)

Edit `main.bicepparam`, then:

```bash
RG=rg-gh-runners

# 1) Infrastructure only (workspace, identity, roles, environment)
az deployment group create -g "$RG" \
  --template-file infra/bicep/main.bicep \
  --parameters infra/bicep/main.bicepparam \
  --parameters deployJob=false

# 2) Build and push the runner image to ACR
./scripts/build-image.sh        # or: az acr build -r <acr-name> -t github-actions-runner:2.338.2 runner/

# 3) Everything including the Container Apps job
az deployment group create -g "$RG" \
  --template-file infra/bicep/main.bicep \
  --parameters infra/bicep/main.bicepparam \
  --parameters deployJob=true
```

Splitting the deployment also gives Azure RBAC time to propagate: the job is created only after the
identity has `AcrPull` and `Key Vault Secrets User`, but a fresh role assignment can take a few
minutes to become effective. If job creation fails with an authorization / secret / image-pull error
right after the roles were assigned, simply re-run the same command.

## Multiple runner jobs

By default (`runners = []`) the template deploys a single job named `jobName` — exactly as before.
To run several runner images in the same environment, list them in `runners`; each entry becomes
its own Container Apps job with its own scale rule. All jobs share the environment, identity,
Key Vault secret and registry.

```bicep
param runners = [
  {
    name: 'default'                       // job caj-gh-runner        -> runs-on: [self-hosted, default]
    imageRepository: 'runner-default'
    labels: 'default'
  }
  {
    name: 'chromium'                      // job caj-gh-runner-chromium -> runs-on: [self-hosted, chromium]
    imageRepository: 'runner-chromium'
    labels: 'chromium'
    maxExecutions: 5
  }
]
```

| Property | Default (fallback) |
|---|---|
| `name` (required, lowercase, unique) | — |
| `jobName` | `jobName` for `name: 'default'`, else `<jobName>-<name>` (max 32 chars) |
| `imageRepository`, `imageTag` | `imageRepository`, `imageTag` |
| `labels` | `runnerLabels` |
| `noDefaultLabels` | `false` |
| `githubRepos` (org scope) | `githubRepos` |
| `cpu`, `memory`, `replicaTimeout`, `minExecutions`, `maxExecutions`, `pollingInterval` | the top-level parameter of the same name |

Build and push every image referenced by `runners` before deploying with `deployJob=true`.

**How workflow jobs are routed.** GitHub assigns a queued job to a runner whose labels contain *all*
of the job's `runs-on` labels, and the KEDA `github-runner` scaler mirrors this: it counts a queued
job for a Container Apps job when the job's labels ⊆ the runner's labels, where the runner's labels
are `labels` **plus** `self-hosted,linux,x64` unless `noDefaultLabels` is set.

- `runs-on: [self-hosted, default]` → only the **default** job scales and runs it.
- `runs-on: [self-hosted, chromium]` → only the **chromium** job.
- `runs-on: self-hosted` (no image label) → **both** jobs match and both start a runner; one of them
  idles until `replicaTimeout`. Give every job a distinct label and always name it in `runs-on`.

Alternative: `noDefaultLabels: true` registers a job's runners with its own labels only
(`config.sh --no-default-labels`, scale rule `noDefaultLabels: 'true'`), so plain `self-hosted` jobs
can't match it and workflows use `runs-on: chromium`. It requires non-empty `labels`; the deployment
fails otherwise (`fail()` in `modules/runner-job.bicep`). See [docs/using-runners.md](../../docs/using-runners.md).

## ARM template

```bash
az deployment group create -g rg-gh-runners \
  --template-file infra/arm/azuredeploy.json \
  --parameters @infra/arm/azuredeploy.parameters.json \
  --parameters deployJob=false     # then deployJob=true after the image is built
```

The ARM template can also be used with a portal "Deploy to Azure" button
(`https://portal.azure.com/#create/Microsoft.Template/uri/<url-encoded raw URL of azuredeploy.json>`).

After changing `main.bicep`, regenerate the ARM template:

```bash
az bicep build --file infra/bicep/main.bicep --outfile infra/arm/azuredeploy.json
```

## Outputs

`environmentId`, `jobName` (first/default job; empty when `deployJob=false`), `jobNames` (all jobs;
empty array when `deployJob=false`), `identityId`, `identityPrincipalId`.
