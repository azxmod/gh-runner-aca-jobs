variable "github_owner" {
  description = "Organization (or user) the GitHub App is installed on."
  type        = string
}

variable "github_base_url" {
  description = "GitHub API base URL. GHES: https://ghes.example.com/api/v3/"
  type        = string
  default     = "https://api.github.com/"
}

variable "github_app_installation_id" {
  description = "Installation ID of the existing GitHub App installation (GITHUB_APP_INSTALLATION_ID)."
  type        = string
}

variable "repositories" {
  description = "Repository names (without owner) the installation may access. Must be non-empty; the installation must use \"Only select repositories\"."
  type        = set(string)

  validation {
    condition     = length(var.repositories) > 0
    error_message = "repositories must contain at least one repository name."
  }
}
