# Troubleshooting

Start with:

```bash
scripts/status.sh --logs
az containerapp job show -n <job> -g <rg> --query properties.configuration.eventTriggerConfig.scale.rules[0]
```

## Workflow stays "Queued", no executions start

- **Labels don't match.** `runs-on` must be satisfiable by the runner labels: `self-hosted`, `linux`, `x64` plus `RUNNER_LABELS`. A job asking for a label you didn't configure is never picked up.
- **The scaler can't authenticate.**
  - App mode: is the App installed on that repo or org, and is `GITHUB_APP_INSTALLATION_ID` correct?
  - Does the Key Vault secret contain the full PEM, including the `BEGIN`/`END` lines?
  - PAT: has it expired?
- **The identity can't read the secret.** The job shows a secret error. Check that the `Key Vault Secrets User` assignment exists. It can take a few minutes to propagate.
- **Org scope with `GITHUB_REPOS` set.** The repo running the workflow must be in that list.
- **Rate limited.** Org scope without `GITHUB_REPOS` uses many API calls. Set `GITHUB_REPOS` or raise `POLLING_INTERVAL`.
- Wait at least `POLLING_INTERVAL` seconds. KEDA polls; it doesn't receive webhooks.

## Execution starts but fails

| Log message | Cause |
|---|---|
| `could not obtain installation token` | Wrong App ID or installation ID, or the key doesn't belong to the App |
| `could not obtain registration token` (403) | App or PAT is missing *Administration: write* (repo scope) or *Self-hosted runners: write* (org scope) |
| `RUNNER_GROUP ...` / `Could not find any self-hosted runner group named ...` | The group doesn't exist, or the repo isn't allowed to use it |
| Image pull errors | `AcrPull` missing, or ARM-audience token auth disabled on the ACR (`scripts/create-acr.sh` enables it) |
| Execution ends as *Failed* after `REPLICA_TIMEOUT` | The workflow job ran too long, or the runner never got a job (see below) |

## Runner started but no job arrived

The scaler counts queued jobs, but another runner may take the job first. The extra runner waits idle until `REPLICA_TIMEOUT`.
This is harmless apart from cost. It then appears as an *offline* runner, which GitHub removes automatically, and ephemeral runners are deregistered.
A lower `REPLICA_TIMEOUT` limits the waste but also caps job duration.

## Docker steps fail

Expected. Container Apps doesn't support Docker-in-Docker. Use GitHub-hosted runners for those jobs, or build images remotely with `az acr build`.
