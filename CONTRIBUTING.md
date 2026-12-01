# Contributing

Issues and pull requests are welcome. For larger changes, open an issue first so we can agree on the approach.

## Ground rules

- The three deployment options (Azure CLI scripts, Bicep/ARM, Terraform) must produce **the same**
  resources and job definition. A change to one usually needs the same change in the others and in
  [docs/architecture.md](docs/architecture.md) (the job contract).
- Keep the template generic: no organization-specific names, IDs or settings in committed files.
  Real deployment values belong in git-ignored files (`*.local.env`, `terraform.tfvars`, `backend.hcl`).
- Update the docs and the `[Unreleased]` section of [CHANGELOG.md](CHANGELOG.md) in the same pull request.

## Checks

CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs on every pull request. Locally:

```bash
shellcheck -x -S warning scripts/*.sh runner/entrypoint.sh tools/*/*.sh
(cd builder && gofmt -l . && go vet ./... && go test ./...)
go -C builder build -o ../build/builder . && build/builder check examples/images/*/
az bicep build --file infra/bicep/main.bicep --outfile infra/arm/azuredeploy.json   # commit the ARM output
(cd infra/terraform && terraform fmt -check -recursive && terraform init -backend=false && terraform validate)
```

## Adding a tool to the catalog

Copy `tools/_template` to `tools/<name>` and fill in `tool.yaml`, `install.sh` and `test.sh`; see
[docs/custom-images.md](docs/custom-images.md). If the tool needs a new resolver, add it to
`builder/internal/resolve` with a published checksum source. Builds must never download unverified files.
Add the tool to an example image if it's broadly useful, then run `build/builder lock` and commit the
lock file and `SOFTWARE.md`.

## Releases

Maintainers release by pushing a version tag; see [docs/releasing.md](docs/releasing.md).
