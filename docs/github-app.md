# GitHub authentication

The runner and the autoscaler both call the GitHub API:

- **The scaler** (KEDA `github-runner`) lists queued workflow jobs.
- **The runner** requests a short-lived *registration token* to register itself.

They share one credential, stored in Key Vault.

## Option A: GitHub App (recommended)

Why use an App:
- It isn't tied to a person.
- Its tokens are short-lived (1 hour), and nothing expires that you have to rotate monthly.
- Permissions are fine-grained.
- It gets higher API rate limits.

### Create it with the script

```bash
scripts/create-github-app.sh [--name my-runners-app]
```

1. A local page opens and forwards you to GitHub with a pre-filled App manifest: permissions set, webhook disabled, private.
2. Click **Create GitHub App**. GitHub requires this human confirmation; there's no fully automated API.
3. The script receives the App ID and private key, and stores the key in Key Vault (`KEY_VAULT_NAME`). It reads the key back to check it matches, then deletes the temporary local copy, so Key Vault holds the only copy.
   If the vault isn't reachable, the key is left in `secrets/<slug>.pem` (git-ignored); store it later with `scripts/store-secret.sh secrets/<slug>.pem`.
4. Open the printed **install link** and install the App:
   - repo scope: on **only** the target repository;
   - org scope: on the organization.
5. Set `GITHUB_APP_ID` in `config.env`.

The App is created under `GITHUB_OWNER`: under the organization if it is one, otherwise under your user.
Creating an App in an organization requires org owner rights, or the "GitHub App manager" role.

### Or create it manually

Go to *Settings → Developer settings → GitHub Apps → New GitHub App* (for an org: *Org settings → Developer settings*).

1. Webhook: **uncheck Active**.
2. Permissions:

   | Scope | Permission | Access |
   |---|---|---|
   | repo | Repository → Actions | Read-only |
   | repo | Repository → Administration | Read & write |
   | repo + org | Repository → Metadata | Read-only (mandatory) |
   | org | Organization → Self-hosted runners | Read & write |
   | org | Repository → Actions | Read-only |

3. *Where can this app be installed*: **Only on this account**.
4. Create it, note the **App ID**, and generate and download a **private key**.
5. Install it on the repository or organization.
6. Run `scripts/store-secret.sh <downloaded>.pem`. It uploads and verifies the key, then deletes the local file. Add `--keep` to keep it.

### Installation ID

`scripts/deploy.sh` looks it up automatically. Bicep and Terraform need it as input:

```bash
scripts/get-installation-id.sh
```

Alternatively, find it in the URL of the installation's settings page: `.../settings/installations/<ID>`.

### Terraform and GitHub Apps

The Terraform GitHub provider **can't create GitHub Apps**; there's no such resource, because GitHub requires the manifest flow above.
Once an App exists, Terraform can manage which repositories its installation covers. See
[`infra/terraform/github-app-installation`](../infra/terraform/github-app-installation).

### Rotating the private key

1. Generate a new key in the App settings.
2. Run `scripts/store-secret.sh new.pem`. The local file is deleted after a verified upload.
3. Wait until new executions succeed (Container Apps refreshes Key Vault references periodically). Restart pickup sooner by re-running `scripts/deploy.sh`.
4. Delete the old key in GitHub.

## Option B: Personal access token

Set `AUTH_MODE="pat"`. Use a **fine-grained** PAT owned by a service or bot account, with:

| Scope | Permission |
|---|---|
| repo | Repository: Actions **read**, Administration **read & write**, Metadata **read** |
| org | Organization: Self-hosted runners **read & write**, plus Repository: Actions **read**, Metadata **read** on the watched repos |

Store it with `GITHUB_PAT=... scripts/store-secret.sh`, or run the script without it to be prompted.
PATs expire, so put a reminder in place and rotate with the same command.
