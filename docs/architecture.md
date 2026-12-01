# Architecture

```mermaid
flowchart LR
    subgraph GitHub["GitHub (repo / org)"]
        WF["Workflow job queued<br/>runs-on: self-hosted"]
        APP["GitHub App<br/>(or PAT)"]
    end

    subgraph Prereq["Prerequisites"]
        ACR[("Container Registry<br/>runner image")]
        KV[("Key Vault<br/>App key / PAT")]
    end

    subgraph RG["Resource group"]
        LAW[("Log Analytics<br/>new or existing")]
        MI["Managed identity<br/>new or existing"]
        subgraph CAE["Container Apps environment (optional VNet subnet)"]
            JOB["Container Apps job<br/>event trigger"]
            SCALE["Scale rule<br/>KEDA github-runner"]
            EXEC["Job execution<br/>runner container"]
        end
    end

    SCALE -- "polls queue" --> WF
    SCALE -- "1 queued job ⇒ 1 execution" --> JOB
    JOB --> EXEC
    MI -- "AcrPull" --> ACR
    MI -- "Key Vault Secrets User" --> KV
    JOB -. "pull image via MI" .-> ACR
    JOB -. "secret reference via MI" .-> KV
    EXEC -- "JWT → installation token → registration token" --> APP
    EXEC -- "register --ephemeral, run 1 job, exit" --> WF
    CAE -- "logs" --> LAW
```

## Run sequence

What happens from a push to a finished job:

```mermaid
sequenceDiagram
    autonumber
    actor Dev as Developer
    participant GH as GitHub
    participant KEDA as Scale rule<br/>(KEDA github-runner)
    participant Job as Container Apps job
    participant KV as Key Vault
    participant R as Runner container

    Dev->>GH: push / workflow_dispatch
    GH->>GH: job queued (runs-on: self-hosted)
    loop every POLLING_INTERVAL seconds
        KEDA->>GH: list queued jobs (GitHub App / PAT)
    end
    KEDA->>Job: 1 queued job ⇒ start 1 execution
    Job->>KV: resolve secret (managed identity)
    Job->>R: start container (image from ACR)
    R->>GH: App JWT → installation token → registration token
    R->>GH: config.sh --ephemeral, run.sh
    GH->>R: assign the workflow job
    R->>GH: run steps, report result
    R-->>Job: exit ⇒ execution completed, runner deregistered
```

## Runner entrypoint

The entrypoint (`runner/entrypoint.sh`) runs this sequence in each execution:

```mermaid
flowchart LR
    A[Start] --> B{AUTH_MODE}
    B -- app --> C[Sign JWT with App key] --> D[Installation token]
    B -- pat --> E[Use PAT]
    D --> F[Registration token]
    E --> F
    F --> G[Unset credentials] --> H["config.sh --ephemeral"] --> I["run.sh: one job"] --> J[Exit]
```

All three deployment options (Azure CLI scripts, Bicep/ARM, Terraform) produce **the same** resources and job definition.

## Resources

| Resource | Created by | Notes |
|---|---|---|
| Container registry | prerequisite (`scripts/create-acr.sh`) | holds the runner image (`scripts/build-image.sh` or CI) |
| Key Vault | prerequisite (`scripts/create-keyvault.sh`) | RBAC mode; secret uploaded with `scripts/store-secret.sh` |
| GitHub App | prerequisite (`scripts/create-github-app.sh`) | or a PAT when `AUTH_MODE=pat` |
| Log Analytics workspace | deployment, **or existing** | `LOG_ANALYTICS_WORKSPACE_ID` set ⇒ reused |
| User-assigned managed identity | deployment, **or existing** | `IDENTITY_ID` set ⇒ reused |
| Role assignments | deployment (`ASSIGN_ROLES=true`) | identity → `AcrPull` on registry, `Key Vault Secrets User` on vault |
| Container Apps environment | deployment | workload-profiles environment (`Consumption` profile); optional VNet subnet |
| Container Apps job | deployment | event-driven |

## Job definition (contract)

### Secrets (Key Vault references, identity = the managed identity)

| `AUTH_MODE` | Job secret name | Key Vault secret (default name) |
|---|---|---|
| `app` | `github-app-key` | `github-app-private-key` — PEM contents |
| `pat` | `github-pat` | `github-pat` — token |

Key Vault URL format: `https://<vault>.vault.azure.net/secrets/<name>` (versionless ⇒ rotation picked up automatically).

### Container environment variables

| Variable | Value |
|---|---|
| `AUTH_MODE` | `app` / `pat` |
| `GH_APP_ID` | App ID (app) |
| `GH_APP_INSTALLATION_ID` | Installation ID (app) |
| `GH_APP_PRIVATE_KEY` | `secretref:github-app-key` (app) |
| `GH_PAT` | `secretref:github-pat` (pat) |
| `RUNNER_SCOPE` | `repo` / `org` |
| `GH_OWNER` | owner / org |
| `GH_REPO` | repo name (repo scope) |
| `GH_URL` | `https://github.com` or GHES URL |
| `GH_API_URL` | `https://api.github.com` or `https://<ghes>/api/v3` |
| `RUNNER_LABELS` | extra labels (only if set) |
| `RUNNER_NO_DEFAULT_LABELS` | `true` for specialised runners (only if set) |
| `RUNNER_GROUP` | runner group (org scope, only if set) |
| `RUNNER_NAME_PREFIX` | name prefix |

### Scale rule

- name `github-runner`, type `github-runner`
- metadata:
  - `githubApiURL` = GitHub API URL
  - `owner` = owner / org
  - `runnerScope` = `repo` / `org`
  - `repos` = repo name (repo scope) or `GITHUB_REPOS` (org scope, omitted if empty)
  - `labels` = `RUNNER_LABELS` (omitted if empty)
  - `noDefaultLabels` = `true` (only when `RUNNER_NO_DEFAULT_LABELS`)
  - `targetWorkflowQueueLength` = `1`
  - `enableEtags` = `true`
  - `applicationID`, `installationID` (app mode only)
- auth: `appKey` → `github-app-key` (app) or `personalAccessToken` → `github-pat` (pat)

### Several jobs

Each runner job (one per image) repeats the definition above with its own name, image, labels, sizing and
scaling; all share the environment, identity, Key Vault secret and registry. See [using-runners.md](using-runners.md).

### Job settings

`triggerType=Event`, `replicaTimeout`, `replicaRetryLimit=0`, `parallelism=1`, `replicaCompletionCount=1`,
`minExecutions`, `maxExecutions`, `pollingInterval`, workload profile `Consumption`,
registry `<acr>.azurecr.io` with identity = managed identity, CPU/memory from config.
