// Example parameters - mirrors config.env (UPPER_SNAKE -> camelCase).
// RESOURCE_GROUP / AZ_SUBSCRIPTION_ID are chosen on the command line (az deployment group create -g ...).
using 'main.bicep'

// --- Azure -------------------------------------------------------------------
param location = 'westeurope'
param environmentName = 'cae-gh-runners'
param jobName = 'caj-gh-runner'

// Existing workspace resource ID, or empty to create logAnalyticsWorkspaceName
param logAnalyticsWorkspaceId = ''
param logAnalyticsWorkspaceName = 'log-gh-runners'

// Existing identity resource ID, or empty to create identityName
param identityId = ''
param identityName = 'id-gh-runners'
param assignRoles = true

// Existing subnet resource ID (delegated to Microsoft.App/environments, >= /27), or empty
param infrastructureSubnetId = ''
param internalOnly = false

// --- Container registry ------------------------------------------------------
param acrName = '<acr-name>'                 // e.g. acrghrunners01
param acrResourceGroup = 'rg-gh-runners'     // config.env empty => same as RESOURCE_GROUP
param imageRepository = 'github-actions-runner'
param imageTag = '2.338.2'

// --- Key Vault ---------------------------------------------------------------
param keyVaultName = '<key-vault-name>'
param keyVaultResourceGroup = 'rg-gh-runners' // config.env empty => same as RESOURCE_GROUP
param keyVaultSecretName = ''                 // empty => github-app-private-key (app) / github-pat (pat)

// --- GitHub ------------------------------------------------------------------
param authMode = 'app'
param githubUrl = 'https://github.com'
param githubApiUrl = 'https://api.github.com'

param runnerScope = 'repo'
param githubOwner = '<org-or-user>'
param githubRepo = '<repo-name>'
param githubRepos = ''
param runnerLabels = ''
param runnerGroup = ''
param runnerNamePrefix = 'aca'

// GitHub App (authMode = 'app'); the installation ID is required here (no automatic lookup)
param githubAppId = '<app-id>'
param githubAppInstallationId = '<installation-id>'

// --- Job sizing & scaling ----------------------------------------------------
param cpu = '2.0'
param memory = '4Gi'
param replicaTimeout = 1800
param minExecutions = 0
param maxExecutions = 10
param pollingInterval = 30

// Stage 1: false (infra only), build the image, stage 2: true
param deployJob = true

// --- Multiple runner jobs (optional) -----------------------------------------
// Empty => one job named jobName built from the parameters above (single-runner setup).
// Otherwise one job per entry, all in the same environment; missing properties fall back
// to the top-level parameters (imageRepository, imageTag, runnerLabels, githubRepos, cpu,
// memory, replicaTimeout, minExecutions, maxExecutions, pollingInterval).
// Job name: jobName for name 'default', else '<jobName>-<name>' (or set jobName explicitly).
param runners = []
// Example: one job per image, each with its own label (runs-on: [self-hosted, default] / [self-hosted, chromium])
// param runners = [
//   {
//     name: 'default'                      // job caj-gh-runner
//     imageRepository: 'runner-default'
//     labels: 'default'
//   }
//   {
//     name: 'chromium'                     // job caj-gh-runner-chromium
//     imageRepository: 'runner-chromium'
//     labels: 'chromium'
//     // noDefaultLabels: true             // register ONLY as 'chromium' (runs-on: chromium)
//     // githubRepos: 'web-app'           // org scope: watch only these repositories
//     // cpu: '1.0'
//     // memory: '2Gi'
//     // maxExecutions: 3
//   }
// ]
