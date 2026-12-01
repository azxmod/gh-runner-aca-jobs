# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/). The release workflow publishes the section matching the
tag as the release notes (see [docs/releasing.md](docs/releasing.md)).

## [Unreleased]

## [0.1.0]

First public release.

### Runners
- Ephemeral, event-driven GitHub Actions runners on Azure Container Apps jobs (KEDA `github-runner`
  scaler): one fresh container per queued job, nothing running while the queue is empty.
- Base image on the official `ghcr.io/actions/actions-runner`, version-pinned and bumped by Dependabot.
- GitHub App authentication (recommended) or a PAT; repository or organization scope; custom labels,
  runner groups, GitHub Enterprise Server.
- Credentials in Key Vault, read by the job through a managed identity; the entrypoint clears them
  before any workflow step runs.
- Several runner jobs per environment, one per image, each with its own labels, size and scaling.

### Deployment
- Three equivalent options: Azure CLI scripts (`config.env`), Bicep / compiled ARM template, Terraform.
- Bring your own or create: Log Analytics workspace, managed identity; optional VNet subnet.
- Scripts for the prerequisites: container registry, Key Vault, GitHub App (manifest flow, key stored
  straight in Key Vault).

### Custom images
- Go `builder`: compose images from a tool catalog, versions pinned in a lock file, one isolated build
  stage per tool, every tool smoke-tested inside the image, generated `SOFTWARE.md`.
- Tool catalog: Node.js and Go (in the toolcache for `actions/setup-*`), Chromium + chromedriver,
  GitHub CLI, Azure CLI, Terraform, PowerShell, yq. All downloads verified against the publisher's SHA-256.
- Example images `default` and `chromium`; reusable workflows to build images and to open version-update PRs.

[Unreleased]: https://github.com/azxmod/gh-runner-aca-jobs/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/azxmod/gh-runner-aca-jobs/releases/tag/v0.1.0
