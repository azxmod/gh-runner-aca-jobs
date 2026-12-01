# Releasing

Releases are tagged `vMAJOR.MINOR.PATCH` ([Semantic Versioning](https://semver.org/)). Pushing a tag
runs [.github/workflows/release.yml](../.github/workflows/release.yml):

1. the full CI (the same jobs as on pull requests); nothing is published if any check fails;
2. the `builder` binaries for linux/darwin × amd64/arm64, stamped with the version (`builder version`);
3. a GitHub release with the binaries, `SHA256SUMS`, `azuredeploy.json` + `azuredeploy.parameters.json`,
   and the matching `CHANGELOG.md` section as release notes.

## Steps

1. Move the `[Unreleased]` entries in [CHANGELOG.md](../CHANGELOG.md) under a new `## [x.y.z]` heading
   and add its compare link at the bottom. Merge that to `main`.
2. Optional: try a pre-release first. Tags with a suffix (`v0.2.0-rc.1`) become pre-releases and use
   the `[0.2.0]` changelog section:
   ```bash
   git tag v0.2.0-rc.1 && git push origin v0.2.0-rc.1
   ```
   Delete it afterwards if you don't want to keep it:
   `gh release delete v0.2.0-rc.1 --cleanup-tag --yes`
3. Tag the release from `main`:
   ```bash
   git switch main && git pull
   git tag v0.2.0 && git push origin v0.2.0
   ```
4. Watch the *Release* workflow. The release appears under *Releases* when it finishes.

If the workflow fails, fix the problem on `main`, delete the tag
(`git push --delete origin v0.2.0 && git tag -d v0.2.0`) and tag again.

## Versioning

- **Major**: breaking changes to inputs: `config.env` variables, Bicep/Terraform parameters, the job
  contract in [architecture.md](architecture.md), `image.yaml` / `tool.yaml` format, reusable workflow inputs.
- **Minor**: new features, tools or options that existing deployments don't have to adopt.
- **Patch**: fixes and documentation.

Instance repositories reference the reusable workflows by tag (`uses: azxmod/gh-runner-aca-jobs/.github/workflows/build-images.yml@v0.1.0`
together with `template-ref: v0.1.0`), so they move to a new release deliberately.
