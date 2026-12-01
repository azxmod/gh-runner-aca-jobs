# Variables map 1:1 to config.env (UPPER_SNAKE -> lower_snake). Terraform-only
# switches (create_resource_group, deploy_job, tags) are grouped at the end.

# --- Azure -------------------------------------------------------------------

variable "subscription_id" {
  description = "AZ_SUBSCRIPTION_ID. Target subscription; null (default) = subscription from the environment (ARM_SUBSCRIPTION_ID or `az account show`)."
  type        = string
  default     = null
}

variable "resource_group_name" {
  description = "RESOURCE_GROUP. Resource group for the environment, job, identity and workspace."
  type        = string
  default     = "rg-gh-runners"
}

variable "location" {
  description = "LOCATION. Azure region."
  type        = string
  default     = "westeurope"
}

variable "environment_name" {
  description = "ENVIRONMENT_NAME. Container Apps environment name (created)."
  type        = string
  default     = "cae-gh-runners"
}

variable "job_name" {
  description = "JOB_NAME. Container Apps job name (created)."
  type        = string
  default     = "caj-gh-runner"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,30}[a-z0-9]$", var.job_name)) && !strcontains(var.job_name, "--")
    error_message = "job_name must be 2-32 chars, lowercase letters, digits and single hyphens, start with a letter and end with a letter or digit."
  }
}

variable "log_analytics_workspace_id" {
  description = "LOG_ANALYTICS_WORKSPACE_ID. Existing Log Analytics workspace resource ID; empty = create one named log_analytics_workspace_name."
  type        = string
  default     = ""

  validation {
    condition     = var.log_analytics_workspace_id == "" || can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.OperationalInsights/workspaces/[^/]+$", var.log_analytics_workspace_id))
    error_message = "log_analytics_workspace_id must be empty or a Microsoft.OperationalInsights/workspaces resource ID."
  }
}

variable "log_analytics_workspace_name" {
  description = "LOG_ANALYTICS_WORKSPACE_NAME. Name of the workspace to create when log_analytics_workspace_id is empty."
  type        = string
  default     = "log-gh-runners"
}

variable "identity_id" {
  description = "IDENTITY_ID. Existing user-assigned managed identity resource ID; empty = create one named identity_name."
  type        = string
  default     = ""

  validation {
    condition     = var.identity_id == "" || can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.ManagedIdentity/userAssignedIdentities/[^/]+$", var.identity_id))
    error_message = "identity_id must be empty or a Microsoft.ManagedIdentity/userAssignedIdentities resource ID."
  }
}

variable "identity_name" {
  description = "IDENTITY_NAME. Name of the managed identity to create when identity_id is empty."
  type        = string
  default     = "id-gh-runners"
}

variable "assign_roles" {
  description = "ASSIGN_ROLES. Grant the identity AcrPull on the registry and \"Key Vault Secrets User\" on the vault. Set false if someone else assigned them."
  type        = bool
  default     = true
}

variable "infrastructure_subnet_id" {
  description = "INFRASTRUCTURE_SUBNET_ID. Existing subnet resource ID (delegated to Microsoft.App/environments, >= /27) for VNet injection; empty = no VNet."
  type        = string
  default     = ""

  validation {
    condition     = var.infrastructure_subnet_id == "" || can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.Network/virtualNetworks/[^/]+/subnets/[^/]+$", var.infrastructure_subnet_id))
    error_message = "infrastructure_subnet_id must be empty or a Microsoft.Network/virtualNetworks/subnets resource ID."
  }
}

variable "internal_only" {
  description = "INTERNAL_ONLY. Internal load balancer for the environment; only applied when infrastructure_subnet_id is set."
  type        = bool
  default     = false
}

# --- Container registry ------------------------------------------------------

variable "acr_name" {
  description = "ACR_NAME. Existing Azure Container Registry name holding the runner image."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{5,50}$", var.acr_name))
    error_message = "acr_name must be 5-50 lowercase letters/digits (the registry name, not the login server)."
  }
}

variable "acr_resource_group" {
  description = "ACR_RESOURCE_GROUP. Resource group of the registry; empty = resource_group_name."
  type        = string
  default     = ""
}

variable "image_repository" {
  description = "IMAGE_REPOSITORY. Repository of the runner image in the registry."
  type        = string
  default     = "github-actions-runner"
}

variable "image_tag" {
  description = "IMAGE_TAG. Runner image tag (default matches the runner version in runner/Dockerfile)."
  type        = string
  default     = "2.338.2"
}

# --- Key Vault ---------------------------------------------------------------

variable "key_vault_name" {
  description = "KEY_VAULT_NAME. Existing RBAC-enabled Key Vault holding the GitHub App private key or PAT."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9-]{1,22}[a-zA-Z0-9]$", var.key_vault_name))
    error_message = "key_vault_name must be 3-24 chars, letters/digits/hyphens, start with a letter."
  }
}

variable "key_vault_resource_group" {
  description = "KEY_VAULT_RESOURCE_GROUP. Resource group of the vault; empty = resource_group_name."
  type        = string
  default     = ""
}

variable "key_vault_secret_name" {
  description = "KEY_VAULT_SECRET_NAME. Vault secret name; empty = \"github-app-private-key\" (app) / \"github-pat\" (pat)."
  type        = string
  default     = ""
}

# --- GitHub ------------------------------------------------------------------

variable "auth_mode" {
  description = "AUTH_MODE. \"app\" (GitHub App, recommended) or \"pat\"."
  type        = string
  default     = "app"

  validation {
    condition     = contains(["app", "pat"], var.auth_mode)
    error_message = "auth_mode must be \"app\" or \"pat\"."
  }
}

variable "github_url" {
  description = "GITHUB_URL. https://github.com or the GHES URL."
  type        = string
  default     = "https://github.com"

  validation {
    condition     = can(regex("^https?://", var.github_url))
    error_message = "github_url must start with https:// (or http://)."
  }
}

variable "github_api_url" {
  description = "GITHUB_API_URL. https://api.github.com or https://<ghes>/api/v3."
  type        = string
  default     = "https://api.github.com"

  validation {
    condition     = can(regex("^https?://", var.github_api_url))
    error_message = "github_api_url must start with https:// (or http://)."
  }
}

variable "runner_scope" {
  description = "RUNNER_SCOPE. \"repo\" (one repository) or \"org\" (organization-level runners)."
  type        = string
  default     = "repo"

  validation {
    condition     = contains(["repo", "org"], var.runner_scope)
    error_message = "runner_scope must be \"repo\" or \"org\"."
  }
}

variable "github_owner" {
  description = "GITHUB_OWNER. Organization or user name."
  type        = string

  validation {
    condition     = length(trimspace(var.github_owner)) > 0
    error_message = "github_owner is required."
  }
}

variable "github_repo" {
  description = "GITHUB_REPO. Repository name (required when runner_scope = \"repo\")."
  type        = string
  default     = ""
}

variable "github_repos" {
  description = "GITHUB_REPOS. Org scope (optional): comma-separated repositories the scaler watches; empty = all (more API calls)."
  type        = string
  default     = ""
}

variable "runner_labels" {
  description = "RUNNER_LABELS. Extra comma-separated labels (self-hosted,linux,x64 are always added)."
  type        = string
  default     = ""
}

variable "runner_group" {
  description = "RUNNER_GROUP. Runner group (org scope only, optional)."
  type        = string
  default     = ""
}

variable "runner_name_prefix" {
  description = "RUNNER_NAME_PREFIX. Prefix of the runner name (suffix = replica hostname)."
  type        = string
  default     = "aca"
}

variable "github_app_id" {
  description = "GITHUB_APP_ID. GitHub App ID (required when auth_mode = \"app\")."
  type        = string
  default     = ""
}

variable "github_app_installation_id" {
  description = "GITHUB_APP_INSTALLATION_ID. Installation ID of the App on the owner (required when auth_mode = \"app\"; Terraform does not look it up)."
  type        = string
  default     = ""
}

# --- Job sizing & scaling ----------------------------------------------------

variable "cpu" {
  description = "CPU. vCPU per runner replica (Consumption: 0.25-4, with memory = 2 x cpu Gi)."
  type        = number
  default     = 2.0
}

variable "memory" {
  description = "MEMORY. Memory per runner replica, e.g. \"4Gi\"."
  type        = string
  default     = "4Gi"

  validation {
    condition     = can(regex("^[0-9]+(\\.[0-9]+)?Gi$", var.memory))
    error_message = "memory must look like \"4Gi\" or \"0.5Gi\"."
  }
}

variable "replica_timeout" {
  description = "REPLICA_TIMEOUT. Seconds; max duration of one runner (= one workflow job)."
  type        = number
  default     = 1800

  validation {
    condition     = var.replica_timeout >= 1
    error_message = "replica_timeout must be >= 1."
  }
}

variable "min_executions" {
  description = "MIN_EXECUTIONS. Minimum job executions per polling interval."
  type        = number
  default     = 0

  validation {
    condition     = var.min_executions >= 0
    error_message = "min_executions must be >= 0."
  }
}

variable "max_executions" {
  description = "MAX_EXECUTIONS. Maximum concurrent job executions (= runners)."
  type        = number
  default     = 10

  validation {
    condition     = var.max_executions >= 1
    error_message = "max_executions must be >= 1."
  }
}

variable "polling_interval" {
  description = "POLLING_INTERVAL. Seconds between scale rule evaluations."
  type        = number
  default     = 30

  validation {
    condition     = var.polling_interval >= 1
    error_message = "polling_interval must be >= 1."
  }
}

# --- Terraform-only ----------------------------------------------------------

variable "runners" {
  description = <<-EOT
    Runner jobs, one per image, keyed by a short name. Empty = one job ("default") from the top-level
    variables. Unset fields fall back to the top-level variables. Job name: job_name for "default",
    otherwise "<job_name>-<key>". Use no_default_labels = true (with labels) for specialised runners:
    they register only with their labels and start only for `runs-on: <label>`.
  EOT
  type = map(object({
    job_name          = optional(string)
    image_repository  = optional(string)
    image_tag         = optional(string)
    labels            = optional(string)
    no_default_labels = optional(bool)
    github_repos      = optional(string)
    cpu               = optional(number)
    memory            = optional(string)
    replica_timeout   = optional(number)
    min_executions    = optional(number)
    max_executions    = optional(number)
    polling_interval  = optional(number)
  }))
  default = {}

  validation {
    condition = alltrue([
      for k, r in var.runners : !coalesce(r.no_default_labels, false) || coalesce(r.labels, "") != ""
    ])
    error_message = "A runner with no_default_labels = true needs labels."
  }
  validation {
    condition     = alltrue([for k in keys(var.runners) : can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", k))])
    error_message = "Runner keys must be lowercase letters, digits and hyphens."
  }
}

variable "create_resource_group" {
  description = "Create resource_group_name (true) or use an existing one (false)."
  type        = bool
  default     = true
}

variable "deploy_job" {
  description = "Deploy the Container Apps job. Use false for the first stage (infra only), build/push the image, then apply with true."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Tags applied to created resources."
  type        = map(string)
  default     = {}
}
