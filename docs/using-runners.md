# Using the runners (and running several)

## In a workflow

Every runner job has its own label (one per image). Name it together with `self-hosted`:

```yaml
jobs:
  build:
    runs-on: [self-hosted, default]     # the default image
  e2e:
    runs-on: [self-hosted, chromium]    # the Chromium image
```

Every job runs in a **fresh container** that exits afterwards: nothing persists between jobs, and parallel
jobs get separate containers. What's installed is listed in the image's `SOFTWARE.md`
(also inside the image at `/opt/runner-image/SOFTWARE.md`).

`gh` needs a token, exactly as on GitHub-hosted runners:

```yaml
      - run: gh pr list
        env:
          GH_TOKEN: ${{ github.token }}
```

Limits: no Docker (no `container:`, `services:`, Docker actions or `docker build`), Linux x64 only, max
`REPLICA_TIMEOUT` per job.

## Several runner jobs (one per image)

One Container Apps environment can host several runner **jobs**, each with its own image, labels, size
and scaling - e.g. a lean default image for most CI and a heavy Chromium image for browser tests.

```mermaid
flowchart LR
    Q1["runs-on: [self-hosted, default]"] --> J1["job caj-gh-runner<br/>image: runner-default<br/>labels: self-hosted, linux, x64, default"]
    Q2["runs-on: [self-hosted, chromium]"] --> J2["job caj-gh-runner-chromium<br/>image: runner-chromium<br/>labels: self-hosted, linux, x64, chromium"]
    J1 & J2 --- ENV["one environment, identity, Key Vault, GitHub App"]
```

### Labels: always name the image label

A queued job matches a runner when **all the job's labels are among the runner's labels**
([GitHub docs](https://docs.github.com/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job));
the scaler applies the same rule. So:

| `runs-on` | default runner (`…, default`) | chromium runner (`…, chromium`) |
|---|---|---|
| `[self-hosted, default]` | ✓ | ✗ |
| `[self-hosted, chromium]` | ✗ | ✓ |
| `self-hosted` (no image label) | ✓ | ✓ - **both** scalers start a runner; one idles until `REPLICA_TIMEOUT` |

Give every runner job a distinct label and always include it in `runs-on`. Avoid plain
`runs-on: self-hosted` once there's more than one runner job.

Alternative: `no_default_labels = true` registers a runner **only** with its own labels
(`runs-on: chromium`). Plain `self-hosted` jobs then can't match it at all, at the cost of a different
`runs-on` style for that image.

### Terraform

```hcl
runners = {
  default = {                                    # runs-on: [self-hosted, default]
    image_repository = "runner-default"
    image_tag        = "latest"                  # or a content tag, see custom-images.md
    labels           = "default"
  }
  chromium = {                                   # runs-on: [self-hosted, chromium]
    image_repository = "runner-chromium"
    image_tag        = "latest"
    labels           = "chromium"
    max_executions   = 5
  }
}
```

Job names: `job_name` for `default`, otherwise `<job_name>-<key>`. Unset fields fall back to the
top-level variables. An empty map deploys exactly one job (backwards compatible).

### Bicep

The `runners` parameter takes the same settings as a list (`name`, `imageRepository`, `imageTag`,
`labels`, `noDefaultLabels`, ...) - see [infra/bicep/README.md](../infra/bicep/README.md).

### Azure CLI scripts

Use one config file per runner job; they share the environment, identity and Key Vault, and
`deploy.sh` reuses what exists:

```bash
cp prod.env prod-chromium.env
# in prod-chromium.env:
#   JOB_NAME="caj-gh-runner-chromium"
#   IMAGE_REPOSITORY="runner-chromium"  IMAGE_TAG="2.338.2-8cb7192bee46"
#   RUNNER_LABELS="chromium"
CONFIG_FILE=prod-chromium.env scripts/deploy.sh
```

## Org scope: which repositories can use the runners

With `RUNNER_SCOPE=org`, runners register to the organization's runner group (`RUNNER_GROUP`, default
"Default"). The scaler only starts runners for queued jobs in the watched repositories (`GITHUB_REPOS`,
per runner job via `github_repos`), and the GitHub App must be installed on them. On GitHub Team /
Enterprise, restrict the runner group to those repositories as well; on the Free plan the Default group
can't be restricted.
