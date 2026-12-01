# Self-hosted GitHub Actions runners as event-driven Azure Container Apps jobs.
# Contract: docs/architecture.md (same resources/job definition as scripts and Bicep).

locals {
  acr_resource_group       = var.acr_resource_group != "" ? var.acr_resource_group : var.resource_group_name
  key_vault_resource_group = var.key_vault_resource_group != "" ? var.key_vault_resource_group : var.resource_group_name

  is_app  = var.auth_mode == "app"
  is_repo = var.runner_scope == "repo"

  # Key Vault secret + job secret names per auth mode (contract: "Secrets").
  key_vault_secret_name = var.key_vault_secret_name != "" ? var.key_vault_secret_name : (local.is_app ? "github-app-private-key" : "github-pat")
  job_secret_name       = local.is_app ? "github-app-key" : "github-pat"
  # Versionless URL => secret rotation is picked up without redeploying.
  key_vault_secret_url = "https://${var.key_vault_name}.vault.azure.net/secrets/${local.key_vault_secret_name}"

  acr_login_server = "${var.acr_name}.azurecr.io"

  # Existing identity: parse the ID to look it up (principal_id needed for role assignments).
  existing_identity = var.identity_id != "" ? provider::azurerm::parse_resource_id(var.identity_id) : null
  identity_id       = var.identity_id != "" ? data.azurerm_user_assigned_identity.existing[0].id : azurerm_user_assigned_identity.this[0].id
  identity_principal_id = (var.identity_id != ""
    ? data.azurerm_user_assigned_identity.existing[0].principal_id
  : azurerm_user_assigned_identity.this[0].principal_id)

  resource_group_name = var.create_resource_group ? azurerm_resource_group.this[0].name : data.azurerm_resource_group.this[0].name

  log_analytics_workspace_id = var.log_analytics_workspace_id != "" ? var.log_analytics_workspace_id : azurerm_log_analytics_workspace.this[0].id

  # Runner jobs: one per entry in var.runners (one per image). An empty map gives a single job
  # ("default") built from the top-level variables. Unset fields fall back to the top-level values.
  runner_defs = length(var.runners) > 0 ? var.runners : { default = {} }
  runners = {
    for k, r in local.runner_defs : k => {
      job_name          = coalesce(try(r.job_name, null), k == "default" ? var.job_name : "${var.job_name}-${k}")
      image             = "${local.acr_login_server}/${coalesce(try(r.image_repository, null), var.image_repository)}:${coalesce(try(r.image_tag, null), var.image_tag)}"
      labels            = coalesce(try(r.labels, null), var.runner_labels, "-") == "-" ? "" : coalesce(try(r.labels, null), var.runner_labels)
      no_default_labels = coalesce(try(r.no_default_labels, null), false)
      # Repos watched by the scaler: the repo (repo scope) or GITHUB_REPOS (org scope, optional, per runner).
      repos            = local.is_repo ? var.github_repo : coalesce(try(r.github_repos, null), var.github_repos, "-") == "-" ? "" : coalesce(try(r.github_repos, null), var.github_repos)
      cpu              = coalesce(try(r.cpu, null), var.cpu)
      memory           = coalesce(try(r.memory, null), var.memory)
      replica_timeout  = coalesce(try(r.replica_timeout, null), var.replica_timeout)
      min_executions   = coalesce(try(r.min_executions, null), var.min_executions)
      max_executions   = coalesce(try(r.max_executions, null), var.max_executions)
      polling_interval = coalesce(try(r.polling_interval, null), var.polling_interval)
    }
  }

  # Scale rule metadata per runner (contract: "Scale rule"); empty optional keys are dropped.
  # KEDA matches a queued job when all its labels are among the runner's labels (+ self-hosted,
  # linux, x64 unless noDefaultLabels) - specialised runners use no_default_labels so they only
  # start for `runs-on: <their label>` and don't compete for plain `runs-on: self-hosted` jobs.
  scale_metadata = {
    for k, r in local.runners : k => merge(
      {
        githubApiURL              = trimsuffix(var.github_api_url, "/")
        owner                     = var.github_owner
        runnerScope               = var.runner_scope
        targetWorkflowQueueLength = "1"
        enableEtags               = "true"
      },
      r.repos != "" ? { repos = r.repos } : {},
      r.labels != "" ? { labels = r.labels } : {},
      r.no_default_labels ? { noDefaultLabels = "true" } : {},
      local.is_app ? {
        applicationID  = var.github_app_id
        installationID = var.github_app_installation_id
      } : {},
    )
  }

  # Container env per runner (contract: "Container environment variables"). Plain values first;
  # secret references are added in the dynamic block below.
  plain_env = {
    for k, r in local.runners : k => merge(
      {
        AUTH_MODE          = var.auth_mode
        RUNNER_SCOPE       = var.runner_scope
        GH_OWNER           = var.github_owner
        GH_URL             = trimsuffix(var.github_url, "/")
        GH_API_URL         = trimsuffix(var.github_api_url, "/")
        RUNNER_NAME_PREFIX = var.runner_name_prefix
      },
      local.is_app ? {
        GH_APP_ID              = var.github_app_id
        GH_APP_INSTALLATION_ID = var.github_app_installation_id
      } : {},
      local.is_repo ? { GH_REPO = var.github_repo } : {},
      r.labels != "" ? { RUNNER_LABELS = r.labels } : {},
      r.no_default_labels ? { RUNNER_NO_DEFAULT_LABELS = "true" } : {},
      !local.is_repo && var.runner_group != "" ? { RUNNER_GROUP = var.runner_group } : {},
    )
  }
  secret_env = {
    (local.is_app ? "GH_APP_PRIVATE_KEY" : "GH_PAT") = local.job_secret_name
  }
}

# --- Resource group ----------------------------------------------------------

resource "azurerm_resource_group" "this" {
  count    = var.create_resource_group ? 1 : 0
  name     = var.resource_group_name
  location = var.location
  tags     = var.tags
}

data "azurerm_resource_group" "this" {
  count = var.create_resource_group ? 0 : 1
  name  = var.resource_group_name
}

# --- Log Analytics (created only when no existing workspace ID is given) -----

resource "azurerm_log_analytics_workspace" "this" {
  count               = var.log_analytics_workspace_id == "" ? 1 : 0
  name                = var.log_analytics_workspace_name
  location            = var.location
  resource_group_name = local.resource_group_name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = var.tags
}

# --- Managed identity (created only when no existing identity ID is given) ---

resource "azurerm_user_assigned_identity" "this" {
  count               = var.identity_id == "" ? 1 : 0
  name                = var.identity_name
  location            = var.location
  resource_group_name = local.resource_group_name
  tags                = var.tags
}

# Note: looked up in the provider's subscription; the existing identity must live there.
data "azurerm_user_assigned_identity" "existing" {
  count               = var.identity_id != "" ? 1 : 0
  name                = local.existing_identity.resource_name
  resource_group_name = local.existing_identity.resource_group_name
}

# --- Role assignments ----------------------------------------------------------

data "azurerm_container_registry" "acr" {
  count               = var.assign_roles ? 1 : 0
  name                = var.acr_name
  resource_group_name = local.acr_resource_group
}

data "azurerm_key_vault" "kv" {
  count               = var.assign_roles ? 1 : 0
  name                = var.key_vault_name
  resource_group_name = local.key_vault_resource_group
}

resource "azurerm_role_assignment" "acr_pull" {
  count                = var.assign_roles ? 1 : 0
  scope                = data.azurerm_container_registry.acr[0].id
  role_definition_name = "AcrPull"
  principal_id         = local.identity_principal_id
  principal_type       = "ServicePrincipal"
  # A freshly created identity may not have replicated to Entra ID yet.
  skip_service_principal_aad_check = var.identity_id == ""
}

resource "azurerm_role_assignment" "kv_secrets_user" {
  count                            = var.assign_roles ? 1 : 0
  scope                            = data.azurerm_key_vault.kv[0].id
  role_definition_name             = "Key Vault Secrets User"
  principal_id                     = local.identity_principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = var.identity_id == ""
}

# RBAC propagation lag: new role assignments can take a minute or more to become
# effective. Creating the job immediately can fail because the platform cannot
# yet pull the image (AcrPull) or resolve the Key Vault reference (Secrets User).
# Re-created only when the assignments change.
resource "time_sleep" "rbac_propagation" {
  count           = var.assign_roles ? 1 : 0
  create_duration = "90s"

  triggers = {
    acr_pull        = azurerm_role_assignment.acr_pull[0].id
    kv_secrets_user = azurerm_role_assignment.kv_secrets_user[0].id
  }
}

# --- Container Apps environment ------------------------------------------------

resource "azurerm_container_app_environment" "this" {
  name                       = var.environment_name
  location                   = var.location
  resource_group_name        = local.resource_group_name
  log_analytics_workspace_id = local.log_analytics_workspace_id
  logs_destination           = "log-analytics"

  infrastructure_subnet_id       = var.infrastructure_subnet_id != "" ? var.infrastructure_subnet_id : null
  internal_load_balancer_enabled = var.infrastructure_subnet_id != "" ? var.internal_only : null

  # infrastructure_resource_group_name is left unset: Azure generates the
  # platform-managed "ME_<env>_<rg>_<location>" group and the provider suppresses
  # the diff for the generated name when a workload_profile is present.
  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }

  tags = var.tags

  lifecycle {
    # Cross-variable checks (variable validations can't reference other variables
    # before Terraform 1.9). Evaluated at plan time, before anything is created.
    precondition {
      condition     = var.runner_scope != "repo" || var.github_repo != ""
      error_message = "github_repo is required when runner_scope = \"repo\"."
    }
    precondition {
      condition     = var.auth_mode != "app" || (var.github_app_id != "" && var.github_app_installation_id != "")
      error_message = "github_app_id and github_app_installation_id are required when auth_mode = \"app\"."
    }
    precondition {
      condition     = var.runner_group == "" || var.runner_scope == "org"
      error_message = "runner_group is only supported with runner_scope = \"org\"."
    }
    precondition {
      condition     = !var.internal_only || var.infrastructure_subnet_id != ""
      error_message = "internal_only = true requires infrastructure_subnet_id."
    }
  }
}

# --- Container Apps job (stage 2: deploy_job = true, after the image is pushed) --

# Existing single-job deployments: the job moves to the "default" key without being recreated.
moved {
  from = azurerm_container_app_job.this[0]
  to   = azurerm_container_app_job.this["default"]
}

resource "azurerm_container_app_job" "this" {
  for_each                     = var.deploy_job ? local.runners : {}
  name                         = each.value.job_name
  location                     = var.location
  resource_group_name          = local.resource_group_name
  container_app_environment_id = azurerm_container_app_environment.this.id
  workload_profile_name        = "Consumption"

  replica_timeout_in_seconds = each.value.replica_timeout
  replica_retry_limit        = 0

  identity {
    type         = "UserAssigned"
    identity_ids = [local.identity_id]
  }

  # Key Vault reference read with the managed identity; no secret value in state.
  secret {
    name                = local.job_secret_name
    key_vault_secret_id = local.key_vault_secret_url
    identity            = local.identity_id
  }

  registry {
    server   = local.acr_login_server
    identity = local.identity_id
  }

  event_trigger_config {
    parallelism              = 1
    replica_completion_count = 1

    scale {
      min_executions              = each.value.min_executions
      max_executions              = each.value.max_executions
      polling_interval_in_seconds = each.value.polling_interval

      rules {
        name             = "github-runner"
        custom_rule_type = "github-runner"
        metadata         = local.scale_metadata[each.key]

        authentication {
          secret_name       = local.job_secret_name
          trigger_parameter = local.is_app ? "appKey" : "personalAccessToken"
        }
      }
    }
  }

  template {
    container {
      name   = "runner"
      image  = each.value.image
      cpu    = each.value.cpu
      memory = each.value.memory

      dynamic "env" {
        for_each = local.plain_env[each.key]
        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.secret_env
        content {
          name        = env.key
          secret_name = env.value
        }
      }
    }
  }

  tags = var.tags

  # The identity must hold AcrPull / Key Vault Secrets User before the job is
  # created (image pull + Key Vault reference are resolved at create time).
  # time_sleep waits out RBAC propagation after the assignments are created.
  depends_on = [
    azurerm_role_assignment.acr_pull,
    azurerm_role_assignment.kv_secrets_user,
    time_sleep.rbac_propagation,
  ]
}
