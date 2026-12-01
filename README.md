# Self-hosted GitHub Actions runners on Azure Container Apps jobs

[![CI](https://github.com/azxmod/gh-runner-aca-jobs/actions/workflows/ci.yml/badge.svg)](https://github.com/azxmod/gh-runner-aca-jobs/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/azxmod/gh-runner-aca-jobs?sort=semver)](https://github.com/azxmod/gh-runner-aca-jobs/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Run ephemeral, autoscaling, self-hosted GitHub Actions runners as **event-driven
[Azure Container Apps jobs](https://learn.microsoft.com/azure/container-apps/jobs)**.
When a workflow job is queued, a fresh container starts, registers as a runner, runs that one job and exits.
Nothing runs (and nothing is billed for compute) while the queue is empty.

Based on the Microsoft tutorial
[Deploy self-hosted CI/CD runners with Container Apps jobs](https://learn.microsoft.com/azure/container-apps/tutorial-ci-cd-runners-jobs?pivots=container-apps-jobs-self-hosted-ci-cd-github-actions),
made generic and production-oriented:

- **Official runner image**: built on `ghcr.io/actions/actions-runner` ([actions/runner](https://github.com/actions/runner)), version-pinned and bumped by Dependabot.
- **GitHub App authentication** (recommended), or a PAT.
- **Repository or organization** runners, custom labels, runner groups, GitHub Enterprise Server.
- **Secrets in Key Vault**: the job reads them through a managed identity, so they never appear in config files, templates or Terraform state.
- **Bring your own** Log Analytics workspace, managed identity and VNet subnet, or let the deployment create them.
- **Three ways to deploy**, all producing the same result: Azure CLI scripts, Bicep/ARM, Terraform.

## How it works

```mermaid
flowchart LR
    GH["GitHub<br/>repo or org"]

    subgraph Azure
        JOB["Container Apps job<br/>runners on demand"]
        ACR[("Container Registry<br/>runner image")]
        KV[("Key Vault<br/>GitHub credential")]
        LAW[("Log Analytics<br/>logs")]
    end

    GH <-- "queued jobs ⇄ runners" --> JOB
    ACR --> JOB
    KV --> JOB
    JOB --> LAW
```

- **Container Apps job:** watches GitHub for queued jobs and starts one short-lived runner per job.
- **Container Registry:** holds the runner image.
- **Key Vault:** stores the GitHub App key (or PAT).
- **Log Analytics:** collects the runner logs.

How it works step by step: [docs/architecture.md](docs/architecture.md).

## Repository layout

| Path | What |
|---|---|
| `config.env` | **The only file you edit** for the script-based deployment |
| `runner/` | Base runner image: `Dockerfile` (based on actions/runner) and `entrypoint.sh` |
| `builder/`, `tools/` | Image builder (Go) and the tool catalog for custom images (Chromium, Node.js, Go, ...) |
| `examples/images/` | Example image definitions (`default`, `chromium`), built and tested in CI |
| `scripts/` | Azure CLI scripts: prerequisites, GitHub App creation, image build, deploy, status, cleanup |
| `infra/bicep/`, `infra/arm/` | Bicep template and the compiled ARM template |
| `infra/terraform/` | Terraform configuration |
| `.github/workflows/` | CI, release, image build/push, and reusable workflows for instance repos |
| `docs/` | Detailed documentation |
| `examples/workflow.yml` | Sample workflow that uses the runners |

## Quick start (Azure CLI scripts)

Create your own repository from this template (**Use this template** on GitHub) or download a
[release](https://github.com/azxmod/gh-runner-aca-jobs/releases); your copy holds your configuration and
image definitions. Keep it **private**: see [docs/security.md](docs/security.md).

Requirements: Azure CLI (signed in with `az login`), `bash`, `curl`, `jq`, `openssl`, `python3`.
You need rights to create resources and role assignments in the target subscription.

1. **Configure.** Edit `config.env`. At minimum set:
   - `RESOURCE_GROUP`, `LOCATION`
   - `ACR_NAME`, `KEY_VAULT_NAME`
   - `RUNNER_SCOPE`, `GITHUB_OWNER`, and `GITHUB_REPO` (repo scope)

   Every variable is described in [docs/configuration.md](docs/configuration.md).

2. **Create the prerequisites:**
   ```bash
   scripts/create-acr.sh          # container registry
   scripts/create-keyvault.sh     # RBAC Key Vault (+ grants you Secrets Officer)
   scripts/build-image.sh         # build runner image in ACR (or use the CI pipeline)
   ```

3. **Create the GitHub credential.** Choose one:
   - **GitHub App (recommended):**
     ```bash
     scripts/create-github-app.sh   # browser opens, click "Create GitHub App"
     ```
     The private key goes straight into Key Vault; no local copy is kept. Install the App on the repo or org using the printed link, then set `GITHUB_APP_ID` in `config.env`.
   - **PAT:** set `AUTH_MODE="pat"` and run `scripts/store-secret.sh`, which prompts for the token. Required permissions are in [docs/github-app.md](docs/github-app.md#option-b-personal-access-token).

4. **Deploy:**
   ```bash
   scripts/deploy.sh
   ```

5. **Test.** Copy [examples/workflow.yml](examples/workflow.yml) into the repository's `.github/workflows/`, push, and watch:
   ```bash
   scripts/status.sh --logs
   ```

To deploy with **Bicep/ARM** or **Terraform** instead of step 4, see [infra/bicep/README.md](infra/bicep/README.md) and [infra/terraform/README.md](infra/terraform/README.md).
Steps 1–3 are the same for every option.

## Documentation

- [Architecture](docs/architecture.md): resources and the job definition contract
- [Configuration reference](docs/configuration.md): every variable
- [GitHub App / PAT setup](docs/github-app.md)
- [Networking (VNet)](docs/networking.md)
- [Using the runners, several runner jobs](docs/using-runners.md)
- [Custom runner images](docs/custom-images.md)
- [CI pipeline for the image](docs/ci.md)
- [Security considerations](docs/security.md)
- [Troubleshooting](docs/troubleshooting.md)
- [Releasing](docs/releasing.md) and the [changelog](CHANGELOG.md)

## Limitations

- **No Docker in workflows.** Container Apps can't run Docker-in-Docker. Steps that use `docker`, container actions, `container:` jobs and `services:` fail.
- **Linux x64 only.** Windows and arm64 runners aren't supported.
- **Size and time limits.** Each job runs in a fresh container with at most 4 vCPU / 8 GiB on the Consumption profile, and for at most `REPLICA_TIMEOUT` seconds.
- **Enterprise-level runners (`runnerScope=ent`) aren't covered.** GitHub Apps can't register enterprise runners.

## Custom images

Workflows often need more than the base image. Compose an image from the tool catalog with a few lines of YAML;
the builder pins exact versions in a lock file, builds every tool in its own stage and smoke-tests it inside the image.
See [docs/custom-images.md](docs/custom-images.md).

```yaml
name: runner-web
tools:
  chromium: stable
  node: "24"
  go: "1.27"
apt: [python3]
```

Each image runs as its own runner job (own labels, size and scaling) in the same environment:
`runs-on: [self-hosted, default]` for the default image, `runs-on: [self-hosted, chromium]` for the Chromium one.
See [docs/using-runners.md](docs/using-runners.md).

## Contributing and security

Contributions are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately as
described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
