# Security considerations

- **Use self-hosted runners with private repositories only.** On a public repo, anyone can open a pull request whose workflow runs code on your runner, inside your network.
  For org scope, restrict the runner group to selected repositories.
- **Every job runs in a fresh, ephemeral container.** Nothing persists between jobs. Workflow code still runs with passwordless `sudo` inside the container,
  and with the container's network reach (VNet, private endpoints).
- **Credentials:**
  - The GitHub App private key or PAT lives **only in Key Vault**. The job references it by versionless URL through the managed identity, so it never appears in templates, `config.env` or Terraform state.
  - The entrypoint removes the key and API token from the environment before the runner starts, so workflow steps don't inherit them.
    The App installation token is used only to request a one-time registration token.
  - Anyone who can start or modify the Container Apps job, or read its secrets, can get the credential. Restrict `Microsoft.App/jobs/*` permissions accordingly.
- **The managed identity** is attached to the job and has `AcrPull` and `Key Vault Secrets User`. Workflow steps *can* request tokens for it from the managed-identity endpoint inside the container.
  - Don't grant it anything beyond those two roles.
  - Scope `Key Vault Secrets User` to a vault dedicated to the runners. Better still, assign the role on the individual secret.
- **GitHub App permissions.** Grant the minimum (see [github-app.md](github-app.md)) and install the App only on the repositories that need it.
- **Image supply chain.** The base image is pinned to a version and bumped through reviewed Dependabot PRs. Consider pinning by digest and enabling Defender for Containers scanning on the ACR.
