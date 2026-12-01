// =============================================================================
// One event-driven Container Apps job (KEDA github-runner scaler) for one runner
// image / label set. Deployed by main.bicep once per entry of the effective
// `runners` list; all jobs share the environment, identity, Key Vault secret
// reference and registry. Contract: docs/architecture.md
// =============================================================================

// --- Shared ------------------------------------------------------------------

@description('Azure region.')
param location string

@description('Resource ID of the Container Apps environment.')
param environmentId string

@description('Resource ID of the user-assigned managed identity (ACR pull + Key Vault secret).')
param identityResourceId string

@description('Name of the job secret holding the GitHub App private key / PAT.')
param secretName string

@description('Versionless Key Vault secret URL.')
param keyVaultSecretUrl string

@description('Registry login server (e.g. myacr.azurecr.io).')
param acrLoginServer string

@description('Authentication to GitHub: "app" or "pat".')
@allowed([
  'app'
  'pat'
])
param authMode string

@description('GitHub URL.')
param githubUrl string

@description('GitHub API URL.')
param githubApiUrl string

@description('Runner registration scope: "repo" or "org".')
@allowed([
  'repo'
  'org'
])
param runnerScope string

@description('GitHub organization or user name.')
param githubOwner string

@description('Repository name (repo scope).')
param githubRepo string

@description('Runner group (org scope only, optional).')
param runnerGroup string

@description('Runner name prefix.')
param runnerNamePrefix string

@description('GitHub App ID (app mode).')
param githubAppId string

@description('GitHub App installation ID (app mode).')
param githubAppInstallationId string

// --- Per runner --------------------------------------------------------------

@description('Container Apps job name.')
@minLength(2)
@maxLength(32)
param jobName string

@description('Runner image repository in the registry.')
param imageRepository string

@description('Runner image tag.')
param imageTag string

@description('Runner labels, comma-separated. Empty = none.')
param labels string

@description('Register the runner ONLY with `labels` (no self-hosted,linux,x64) and let the scaler match only jobs requesting those labels.')
param noDefaultLabels bool

@description('Org scope only: comma-separated repositories the scaler watches. Empty = all.')
param githubRepos string

@description('vCPU per runner, as a string (e.g. "2.0").')
param cpu string

@description('Memory per runner (e.g. "4Gi").')
param memory string

@description('Max duration of one runner, in seconds.')
@minValue(60)
param replicaTimeout int

@description('Minimum job executions per polling interval.')
@minValue(0)
param minExecutions int

@description('Maximum concurrent job executions.')
@minValue(1)
param maxExecutions int

@description('Seconds between scale rule evaluations.')
@minValue(1)
param pollingInterval int

// =============================================================================
// Variables
// =============================================================================

var isApp = authMode == 'app'
var isRepoScope = runnerScope == 'repo'

var image = '${acrLoginServer}/${imageRepository}:${imageTag}'

// Validation: a runner without default labels must have at least one label of its own,
// otherwise it would register with no labels at all and no workflow job could target it
// (runner/entrypoint.sh fails the same way at runtime). fail() aborts the deployment.
var validatedLabels = noDefaultLabels && empty(labels)
  ? fail('Runner job "${jobName}": noDefaultLabels=true requires non-empty labels.')
  : labels

var envVars = [
  { name: 'AUTH_MODE', value: authMode }
  ...(isApp
    ? [
        { name: 'GH_APP_ID', value: githubAppId }
        { name: 'GH_APP_INSTALLATION_ID', value: githubAppInstallationId }
        { name: 'GH_APP_PRIVATE_KEY', secretRef: secretName }
      ]
    : [
        { name: 'GH_PAT', secretRef: secretName }
      ])
  { name: 'RUNNER_SCOPE', value: runnerScope }
  { name: 'GH_OWNER', value: githubOwner }
  ...(isRepoScope ? [{ name: 'GH_REPO', value: githubRepo }] : [])
  { name: 'GH_URL', value: githubUrl }
  { name: 'GH_API_URL', value: githubApiUrl }
  ...(empty(validatedLabels) ? [] : [{ name: 'RUNNER_LABELS', value: validatedLabels }])
  // runner/entrypoint.sh passes --no-default-labels to config.sh
  ...(noDefaultLabels ? [{ name: 'RUNNER_NO_DEFAULT_LABELS', value: 'true' }] : [])
  ...(!isRepoScope && !empty(runnerGroup) ? [{ name: 'RUNNER_GROUP', value: runnerGroup }] : [])
  { name: 'RUNNER_NAME_PREFIX', value: runnerNamePrefix }
]

var scaleRepos = isRepoScope ? githubRepo : githubRepos

// KEDA github-runner scaler: a queued workflow job is counted when its requested labels are a
// subset of the runner's labels - `labels` plus the default self-hosted,linux,x64 unless
// noDefaultLabels is 'true'. With labels=chromium, `runs-on: [self-hosted, chromium]` matches
// only this job. With noDefaultLabels as well, it matches only `runs-on: chromium` (the runner
// registers the same way: entrypoint.sh --no-default-labels). Plain `runs-on: self-hosted`
// matches every job that keeps the default labels.
var scaleMetadata = {
  githubApiURL: githubApiUrl
  owner: githubOwner
  runnerScope: runnerScope
  ...(empty(scaleRepos) ? {} : { repos: scaleRepos })
  ...(empty(validatedLabels) ? {} : { labels: validatedLabels })
  ...(noDefaultLabels ? { noDefaultLabels: 'true' } : {})
  targetWorkflowQueueLength: '1'
  enableEtags: 'true'
  ...(isApp ? { applicationID: githubAppId, installationID: githubAppInstallationId } : {})
}

// =============================================================================
// Container Apps job
// =============================================================================

resource job 'Microsoft.App/jobs@2025-07-01' = {
  name: jobName
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${identityResourceId}': {}
    }
  }
  properties: {
    environmentId: environmentId
    workloadProfileName: 'Consumption'
    configuration: {
      triggerType: 'Event'
      replicaTimeout: replicaTimeout
      replicaRetryLimit: 0
      secrets: [
        {
          name: secretName
          keyVaultUrl: keyVaultSecretUrl
          identity: identityResourceId
        }
      ]
      registries: [
        {
          server: acrLoginServer
          identity: identityResourceId
        }
      ]
      eventTriggerConfig: {
        parallelism: 1
        replicaCompletionCount: 1
        scale: {
          minExecutions: minExecutions
          maxExecutions: maxExecutions
          pollingInterval: pollingInterval
          rules: [
            {
              name: 'github-runner'
              type: 'github-runner'
              metadata: scaleMetadata
              auth: [
                {
                  secretRef: secretName
                  triggerParameter: isApp ? 'appKey' : 'personalAccessToken'
                }
              ]
            }
          ]
        }
      }
    }
    template: {
      containers: [
        {
          name: 'runner'
          image: image
          resources: {
            cpu: json(cpu)
            memory: memory
          }
          env: envVars
        }
      ]
    }
  }
}

@description('Name of the Container Apps job.')
output name string = job.name

@description('Resource ID of the Container Apps job.')
output id string = job.id
