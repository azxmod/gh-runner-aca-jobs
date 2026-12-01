// =============================================================================
// Self-hosted GitHub Actions runners as event-driven Azure Container Apps jobs.
// Resource-group-scoped. Parameters map 1:1 to config.env (camelCase).
// Contract: docs/architecture.md
//
// Two-stage flow:
//   1) deployJob=false -> Log Analytics, identity, role assignments, environment
//   2) build/push the runner image to ACR
//   3) deployJob=true  -> also the Container Apps job(s) (one per entry of `runners`)
// =============================================================================
targetScope = 'resourceGroup'

// --- Azure -------------------------------------------------------------------

@description('Azure region for all created resources. (LOCATION)')
param location string = resourceGroup().location

@description('Container Apps environment name (created). (ENVIRONMENT_NAME)')
param environmentName string = 'cae-gh-runners'

@description('Container Apps job name (created). (JOB_NAME)')
param jobName string = 'caj-gh-runner'

@description('Resource ID of an existing Log Analytics workspace (may be in another resource group/subscription). Empty = create one named logAnalyticsWorkspaceName. (LOG_ANALYTICS_WORKSPACE_ID)')
param logAnalyticsWorkspaceId string = ''

@description('Name of the Log Analytics workspace to create when logAnalyticsWorkspaceId is empty. (LOG_ANALYTICS_WORKSPACE_NAME)')
param logAnalyticsWorkspaceName string = 'log-gh-runners'

@description('Resource ID of an existing user-assigned managed identity (may be in another resource group/subscription). Empty = create one named identityName. (IDENTITY_ID)')
param identityId string = ''

@description('Name of the user-assigned managed identity to create when identityId is empty. (IDENTITY_NAME)')
param identityName string = 'id-gh-runners'

@description('Grant the identity AcrPull on the registry and Key Vault Secrets User on the vault. Set false if you cannot assign roles and they were granted for you. (ASSIGN_ROLES)')
param assignRoles bool = true

@description('Resource ID of an existing subnet (delegated to Microsoft.App/environments, at least /27) to inject the environment into. Empty = no VNet. (INFRASTRUCTURE_SUBNET_ID)')
param infrastructureSubnetId string = ''

@description('Internal-only environment (no public endpoint). Only meaningful with infrastructureSubnetId. (INTERNAL_ONLY)')
param internalOnly bool = false

// --- Container registry ------------------------------------------------------

@description('Azure Container Registry name holding the runner image (prerequisite). (ACR_NAME)')
@minLength(5)
@maxLength(50)
param acrName string

@description('Resource group of the container registry. Defaults to the deployment resource group. (ACR_RESOURCE_GROUP)')
param acrResourceGroup string = resourceGroup().name

@description('Runner image repository in the registry. (IMAGE_REPOSITORY)')
param imageRepository string = 'github-actions-runner'

@description('Runner image tag. (IMAGE_TAG)')
param imageTag string = '2.338.2'

// --- Key Vault ---------------------------------------------------------------

@description('RBAC-enabled Key Vault holding the GitHub App private key or PAT (prerequisite). (KEY_VAULT_NAME)')
@minLength(3)
@maxLength(24)
param keyVaultName string

@description('Resource group of the Key Vault. Defaults to the deployment resource group. (KEY_VAULT_RESOURCE_GROUP)')
param keyVaultResourceGroup string = resourceGroup().name

@description('Key Vault secret name. Empty = "github-app-private-key" (authMode=app) or "github-pat" (authMode=pat). (KEY_VAULT_SECRET_NAME)')
param keyVaultSecretName string = ''

// --- GitHub ------------------------------------------------------------------

@description('Authentication to GitHub: "app" (GitHub App, recommended) or "pat". (AUTH_MODE)')
@allowed([
  'app'
  'pat'
])
param authMode string = 'app'

@description('GitHub URL. GHES: https://ghes.example.com (GITHUB_URL)')
param githubUrl string = 'https://github.com'

@description('GitHub API URL. GHES: https://ghes.example.com/api/v3 (GITHUB_API_URL)')
param githubApiUrl string = 'https://api.github.com'

@description('Runner registration scope: "repo" or "org". (RUNNER_SCOPE)')
@allowed([
  'repo'
  'org'
])
param runnerScope string = 'repo'

@description('GitHub organization or user name. (GITHUB_OWNER)')
@minLength(1)
param githubOwner string

@description('Repository name. Required when runnerScope=repo. (GITHUB_REPO)')
param githubRepo string = ''

@description('Org scope only (optional): comma-separated repositories the scaler watches. Empty = all (more API calls). (GITHUB_REPOS)')
param githubRepos string = ''

@description('Extra runner labels, comma-separated (self-hosted,linux,x64 are always added). Empty = none. (RUNNER_LABELS)')
param runnerLabels string = ''

@description('Runner group (org scope only, optional). (RUNNER_GROUP)')
param runnerGroup string = ''

@description('Runner name prefix. (RUNNER_NAME_PREFIX)')
param runnerNamePrefix string = 'aca'

@description('GitHub App ID. Required when authMode=app. (GITHUB_APP_ID)')
param githubAppId string = ''

@description('GitHub App installation ID. Required when authMode=app (unlike scripts/deploy.sh, the template cannot look it up). (GITHUB_APP_INSTALLATION_ID)')
param githubAppInstallationId string = ''

// --- Job sizing & scaling ----------------------------------------------------

@description('vCPU per runner, as a string (e.g. "0.5", "1.0", "2.0"). Must be a valid Consumption CPU/memory combination with memory. (CPU)')
param cpu string = '2.0'

@description('Memory per runner (e.g. "4Gi"). (MEMORY)')
param memory string = '4Gi'

@description('Max duration of one runner (= one workflow job), in seconds. (REPLICA_TIMEOUT)')
@minValue(60)
param replicaTimeout int = 1800

@description('Minimum job executions per polling interval. (MIN_EXECUTIONS)')
@minValue(0)
param minExecutions int = 0

@description('Maximum concurrent job executions. (MAX_EXECUTIONS)')
@minValue(1)
param maxExecutions int = 10

@description('Seconds between scale rule evaluations. (POLLING_INTERVAL)')
@minValue(1)
param pollingInterval int = 30

// --- Deployment control ------------------------------------------------------

@description('Deploy the Container Apps job(s). Set false for the first stage (infrastructure only, before the image exists in ACR).')
param deployJob bool = true

// --- Multiple runner jobs ----------------------------------------------------

@description('One Container Apps job per runner image / label set, all in the same environment.')
type runnerType = {
  @description('Short lowercase name (a-z, 0-9, "-"), unique; used in the job name. "default" keeps jobName as the job name.')
  @minLength(1)
  name: string

  @description('Explicit Container Apps job name. Default: jobName for name="default", else "<jobName>-<name>".')
  @maxLength(32)
  jobName: string?

  @description('Image repository. Default: imageRepository.')
  imageRepository: string?

  @description('Image tag. Default: imageTag.')
  imageTag: string?

  @description('Runner labels, comma-separated. Default: runnerLabels.')
  labels: string?

  @description('Register ONLY with `labels` (no self-hosted,linux,x64) and scale only for jobs requesting them. Requires labels. Default: false.')
  noDefaultLabels: bool?

  @description('Org scope only: repositories this job\'s scaler watches. Default: githubRepos.')
  githubRepos: string?

  @description('vCPU (string). Default: cpu.')
  cpu: string?

  @description('Memory. Default: memory.')
  memory: string?

  @description('Seconds. Default: replicaTimeout.')
  @minValue(60)
  replicaTimeout: int?

  @description('Default: minExecutions.')
  @minValue(0)
  minExecutions: int?

  @description('Default: maxExecutions.')
  @minValue(1)
  maxExecutions: int?

  @description('Default: pollingInterval.')
  @minValue(1)
  pollingInterval: int?
}

@description('Runner jobs to deploy (one job per runner image). Empty = a single job named jobName built from the top-level parameters (same as before). Missing properties fall back to the top-level parameters. (RUNNERS)')
param runners runnerType[] = []

// =============================================================================
// Variables
// =============================================================================

var isApp = authMode == 'app'

var createWorkspace = empty(logAnalyticsWorkspaceId)
var createIdentity = empty(identityId)

// Parse existing resource IDs: /subscriptions/{sub}/resourceGroups/{rg}/providers/{ns}/{type}/{name}
// A same-RG placeholder is parsed when the ID is empty so the expressions stay valid.
var lawIdParts = split(createWorkspace ? '/subscriptions/${subscription().subscriptionId}/resourceGroups/${resourceGroup().name}/providers/Microsoft.OperationalInsights/workspaces/${logAnalyticsWorkspaceName}' : logAnalyticsWorkspaceId, '/')
var identityIdParts = split(createIdentity ? '/subscriptions/${subscription().subscriptionId}/resourceGroups/${resourceGroup().name}/providers/Microsoft.ManagedIdentity/userAssignedIdentities/${identityName}' : identityId, '/')

var secretName = isApp ? 'github-app-key' : 'github-pat'
var effectiveKeyVaultSecretName = !empty(keyVaultSecretName)
  ? keyVaultSecretName
  : (isApp ? 'github-app-private-key' : 'github-pat')
// Versionless secret URL => rotation is picked up automatically.
var keyVaultSecretUrl = 'https://${keyVaultName}${environment().suffixes.keyvaultDns}/secrets/${effectiveKeyVaultSecretName}'

var acrLoginServer = '${acrName}${environment().suffixes.acrLoginServer}'

// =============================================================================
// Log Analytics workspace (created or existing)
// =============================================================================

resource newWorkspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = if (createWorkspace) {
  name: logAnalyticsWorkspaceName
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

resource existingWorkspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = if (!createWorkspace) {
  name: last(lawIdParts)
  scope: resourceGroup(lawIdParts[2], lawIdParts[4])
}

// =============================================================================
// User-assigned managed identity (created or existing)
// =============================================================================

resource newIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = if (createIdentity) {
  name: identityName
  location: location
}

resource existingIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = if (!createIdentity) {
  name: last(identityIdParts)
  scope: resourceGroup(identityIdParts[2], identityIdParts[4])
}

var identityResourceId = createIdentity ? newIdentity.id : identityId
var identityPrincipalId = createIdentity
  ? newIdentity!.properties.principalId
  : existingIdentity!.properties.principalId

// =============================================================================
// Role assignments (ACR and Key Vault may live in other resource groups)
// =============================================================================

module acrRoles 'modules/role-assignments.bicep' = if (assignRoles) {
  name: 'acr-roles-${uniqueString(deployment().name, identityResourceId)}'
  scope: resourceGroup(acrResourceGroup)
  params: {
    principalId: identityPrincipalId
    identityResourceId: identityResourceId
    acrName: acrName
  }
}

module keyVaultRoles 'modules/role-assignments.bicep' = if (assignRoles) {
  name: 'kv-roles-${uniqueString(deployment().name, identityResourceId)}'
  scope: resourceGroup(keyVaultResourceGroup)
  params: {
    principalId: identityPrincipalId
    identityResourceId: identityResourceId
    keyVaultName: keyVaultName
  }
}

// =============================================================================
// Container Apps environment (workload profiles, Consumption)
// =============================================================================

resource managedEnv 'Microsoft.App/managedEnvironments@2025-07-01' = {
  name: environmentName
  location: location
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: createWorkspace
          ? newWorkspace!.properties.customerId
          : existingWorkspace!.properties.customerId
        sharedKey: createWorkspace
          ? newWorkspace!.listKeys().primarySharedKey
          : existingWorkspace!.listKeys().primarySharedKey
      }
    }
    workloadProfiles: [
      {
        name: 'Consumption'
        workloadProfileType: 'Consumption'
      }
    ]
    vnetConfiguration: empty(infrastructureSubnetId)
      ? null
      : {
          infrastructureSubnetId: infrastructureSubnetId
          internal: internalOnly
        }
  }
}

// =============================================================================
// Container Apps jobs (event-driven, KEDA github-runner scaler), one per runner
// =============================================================================

// Empty `runners` => exactly one job equivalent to the single-job template ("default" => jobName).
var defaultRunners runnerType[] = [
  { name: 'default' }
]

// Resolve per-runner overrides against the top-level parameters.
var effectiveRunners = map(empty(runners) ? defaultRunners : runners, r => {
  name: r.name
  jobName: r.?jobName ?? (r.name == 'default' ? jobName : '${jobName}-${r.name}')
  imageRepository: r.?imageRepository ?? imageRepository
  imageTag: r.?imageTag ?? imageTag
  labels: r.?labels ?? runnerLabels
  noDefaultLabels: r.?noDefaultLabels ?? false
  githubRepos: r.?githubRepos ?? githubRepos
  cpu: r.?cpu ?? cpu
  memory: r.?memory ?? memory
  replicaTimeout: r.?replicaTimeout ?? replicaTimeout
  minExecutions: r.?minExecutions ?? minExecutions
  maxExecutions: r.?maxExecutions ?? maxExecutions
  pollingInterval: r.?pollingInterval ?? pollingInterval
})

module jobs 'modules/runner-job.bicep' = [
  for r in effectiveRunners: if (deployJob) {
    name: take('runner-job-${r.name}-${uniqueString(deployment().name)}', 64)
    params: {
      location: location
      environmentId: managedEnv.id
      identityResourceId: identityResourceId
      secretName: secretName
      keyVaultSecretUrl: keyVaultSecretUrl
      acrLoginServer: acrLoginServer
      authMode: authMode
      githubUrl: githubUrl
      githubApiUrl: githubApiUrl
      runnerScope: runnerScope
      githubOwner: githubOwner
      githubRepo: githubRepo
      runnerGroup: runnerGroup
      runnerNamePrefix: runnerNamePrefix
      githubAppId: githubAppId
      githubAppInstallationId: githubAppInstallationId
      jobName: r.jobName
      imageRepository: r.imageRepository
      imageTag: r.imageTag
      labels: r.labels
      noDefaultLabels: r.noDefaultLabels
      githubRepos: r.githubRepos
      cpu: r.cpu
      memory: r.memory
      replicaTimeout: r.replicaTimeout
      minExecutions: r.minExecutions
      maxExecutions: r.maxExecutions
      pollingInterval: r.pollingInterval
    }
    // The identity needs AcrPull and Key Vault Secrets User before a job is created,
    // otherwise image pull / Key Vault secret resolution fails at creation time.
    // NOTE: Azure RBAC propagation can lag a few minutes after assignment. If job creation
    // fails with an authorization error right after the roles were assigned, re-run the
    // deployment (or use the two-stage flow: deployJob=false first, then deployJob=true).
    dependsOn: [
      acrRoles
      keyVaultRoles
    ]
  }
]

// =============================================================================
// Outputs
// =============================================================================

@description('Resource ID of the Container Apps environment.')
output environmentId string = managedEnv.id

@description('Name of the first (default) Container Apps job (empty when deployJob=false).')
output jobName string = deployJob ? jobs[0]!.outputs.name : ''

@description('Names of all Container Apps jobs (empty when deployJob=false).')
output jobNames string[] = deployJob ? map(effectiveRunners, r => r.jobName) : []

@description('Resource ID of the user-assigned managed identity.')
output identityId string = identityResourceId

@description('Principal (object) ID of the user-assigned managed identity.')
output identityPrincipalId string = identityPrincipalId
