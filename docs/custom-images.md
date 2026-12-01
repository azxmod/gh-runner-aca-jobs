# Custom runner images

The base image (`runner/`) contains only the runner, git, curl, jq and sudo. Teams add the software
their workflows need by **composing an image from the tool catalog**. The `builder` (Go, in
`builder/`) turns a short image definition into a tested container image.

Inspired by [actions/runner-images](https://github.com/actions/runner-images), redesigned for containers:

| | runner-images | here |
|---|---|---|
| A tool lives in | install script + toolset JSON + Pester test + docs generator + Packer list | **one folder**: `tool.yaml`, `install.sh`, `test.sh` |
| Versions | resolved at build time, not recorded | **lock file** (`image.lock.json`), committed and updated by PR |
| Build | one long sequential VM provisioning | **one isolated Docker stage per tool**, built in parallel, cached separately |
| Tests | PowerShell/Pester | `test.sh` per tool, run **inside the image during the build** |
| Installed-software list | generated readme per VM image | generated `SOFTWARE.md` per image (also in the image and its labels) |

```mermaid
flowchart LR
    Y["image.yaml<br/>tools + version specs"] -- "builder lock / upgrade" --> L["image.lock.json<br/>exact versions + URLs + checksums"]
    L -- "builder generate" --> D["Dockerfile<br/>base → tool stages ∥ → final → tests"]
    C["tools/&lt;name&gt;/<br/>tool.yaml, install.sh, test.sh"] --> D
    D -- "builder build" --> I[("image in ACR")]
    L --> S["SOFTWARE.md"]
```

## Image definition

```yaml
# images/web/image.yaml
name: runner-web                # repository name in the registry
description: Web app CI - browser tests and a Go backend
labels: [web]                   # runner label this image is deployed with (informational): runs-on: [self-hosted, web]
tools:
  chromium: stable              # channel or milestone ("158")
  node: "24"                    # newest 24.x
  go: ["1.27", "1.26"]          # toolcache tools may list several versions; the first is the default on PATH
apt: [python3]                  # extra Ubuntu packages
env: {}                         # extra environment variables
```

Version specs depend on the tool's resolver: `node` accepts `24`, `24.11`, `24.11.1`, `lts`, `latest`;
`go` accepts `1.27`, `1.27.4`, `stable`; `chromium` accepts `stable`, `beta`, `dev`, `canary` or a milestone.

## Workflow

```bash
go -C builder build -o ../build/builder .        # or: go run ./builder (from builder/)
B=build/builder

$B tools                                  # list the catalog
$B lock    images/web                 # resolve new/changed specs -> image.lock.json + SOFTWARE.md
$B check   images/web                 # lock + SOFTWARE.md up to date? (CI runs this)
$B build   images/web                 # local docker buildx (linux/amd64), tools smoke-tested
$B build   -acr myregistry images/web # build + push with ACR Tasks, no local Docker needed
$B upgrade images/web                 # re-resolve everything to the newest matching versions
```

- `lock` keeps already-locked versions; only new or changed specs are resolved. `upgrade` re-resolves
  everything (the scheduled update workflow uses it and opens a PR).
- Images are tagged `<runner-version>-<content-hash>` (immutable: same definition → same tag) and `latest`.
  Deploy either (`IMAGE_TAG` / `image_tag`):
  - `latest`: every new job execution starts a fresh container from the newest pushed image, so a push
    is a rollout. Simple when you control when images are built; to roll back, re-tag an older content
    tag as `latest` (`az acr import --source <acr>.azurecr.io/<repo>:<old-tag> --image <repo>:latest --force`).
  - the content tag: the deployment records exactly which image runs, and changing it is a reviewable
    Terraform/Bicep change.
- In an instance repo, point the builder at the template with `-template <path>` (or `BUILDER_TEMPLATE`)
  and add instance-specific tools with `-tools ./tools` (or `BUILDER_TOOLS`).

Examples: [`examples/images/default`](../examples/images/default),
[`examples/images/chromium`](../examples/images/chromium). Template CI builds both on every PR.

## Tool catalog

| Tool | Resolver | Toolcache | Notes |
|---|---|---|---|
| `azure-cli` | packages.microsoft.com (`.deb`, noble) | no | `az`; the package bundles its own Python |
| `chromium` | Chrome for Testing + Chromium snapshots | no | headless; wrapper adds `--no-sandbox --disable-dev-shm-usage --disable-gpu` (`$CHROMIUM_FLAGS`); sets `CHROME_BIN`, `PUPPETEER_EXECUTABLE_PATH`, `CHROMEWEBDRIVER` |
| `gh` | cli/cli releases | no | GitHub CLI; set `GH_TOKEN: ${{ github.token }}` in the step, as on hosted runners |
| `go` | go.dev | yes | `actions/setup-go` finds locked versions without downloading |
| `node` | nodejs.org | yes | `actions/setup-node` finds locked versions without downloading |
| `powershell` | PowerShell/PowerShell releases | no | `pwsh`, enables `shell: pwsh` steps |
| `terraform` | releases.hashicorp.com | no | stable releases only |
| `yq` | mikefarah/yq releases | no | the Go yq (as on hosted runners), not Ubuntu's Python `yq` |

Every download is verified against the publisher's SHA-256 at build time. The GitHub-release resolvers
use the GitHub API (60 requests/hour anonymously); set `GITHUB_TOKEN` to lift that limit.

### Toolcache

Toolcache tools are installed exactly where GitHub-hosted runners keep them
(`/opt/hostedtoolcache/<tool>/<version>/x64` with the `.complete` marker, `RUNNER_TOOL_CACHE` set).
`actions/setup-node`/`setup-go` with a matching version are then instant; other versions are still
downloaded on demand (the toolcache is writable by the runner user).

### Chromium notes

- Ubuntu's `chromium-browser` package is a snap wrapper and doesn't work in containers; the tool installs
  the official Chromium snapshot build that matches the current Chrome release (same approach as
  actions/runner-images), plus the matching `chromedriver`.
- Container Apps can't provide Chromium's sandbox, so `--no-sandbox` is always added by the wrapper.
  Run browser jobs only for trusted code (private repositories).
- Puppeteer uses this Chromium (`PUPPETEER_SKIP_DOWNLOAD`, `PUPPETEER_EXECUTABLE_PATH`). Playwright
  pins its own browser builds; run `npx playwright install chromium` in the workflow if you use it.

## Adding a tool

1. `cp -r tools/_template tools/<name>` and edit `tool.yaml`.
2. `install.sh` runs as root in an **isolated stage** and must install only under `$DESTDIR` (copied to `/`
   in the final image). It receives `VERSION`, the resolver's variables (e.g. `URL`, `SHA256`) and, for
   toolcache tools, `TOOLCACHE_DIR`. Verify checksums when the resolver provides them.
3. `test.sh` runs as the `runner` user in the final image during the build and must prove the tool works
   (run it, don't just check the file exists). A failure fails the build.
4. Runtime libraries go to `apt:`, build-only packages to `build_apt:`.
5. If the version source isn't covered by an existing resolver, add one in
   `builder/internal/resolve` (with a unit test) and register it.
6. Tools that need a Docker daemon, systemd or snap can't work on Container Apps; declare them with
   `unsupported:` so the builder refuses them with a clear message.

Team-specific tools can live in the instance repo's own `tools/` directory; a tool there overrides a
catalog tool of the same name.

## Building in CI

Instance repos call the reusable workflows of this template:

- `.github/workflows/build-images.yml`: check, build (PRs) and push (main) images to ACR (OIDC login).
- `.github/workflows/update-images.yml`: scheduled `builder upgrade`, opens a PR with the version changes.

Reference them by a release tag and pass the same tag as `template-ref`, so the workflow and the builder
come from the same version and you upgrade deliberately:

```yaml
jobs:
  images:
    uses: azxmod/gh-runner-aca-jobs/.github/workflows/build-images.yml@v0.1.0
    with:
      template-ref: v0.1.0
      images: images/web
```

The header of each workflow has a complete example. Without CI, use the `builder` binary from a
[release](https://github.com/azxmod/gh-runner-aca-jobs/releases) and pass the template checkout with `-template`.

## Image size and start time

Every job execution pulls the image onto a fresh node, so size matters for start-up time: Chromium adds
about 400 MB, each Go or Node version 100–250 MB. Prefer separate images (and runner jobs with distinct
labels) for heavy, specialised toolsets over one image with everything.
