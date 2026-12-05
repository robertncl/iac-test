variable "tenant_id" {
  description = "Entra ID (Azure AD) tenant ID."
  type        = string
}

variable "subscription_id" {
  description = "Azure subscription that hosts the platform resources and all workload environments."
  type        = string
}

variable "location" {
  description = "Azure region for the platform and workload resource groups."
  type        = string
  default     = "eastus"
}

variable "project" {
  description = "Short project code used in resource names (lowercase letters and digits only)."
  type        = string
  default     = "iactest"

  validation {
    condition     = can(regex("^[a-z0-9]{2,10}$", var.project))
    error_message = "project must be 2-10 lowercase letters or digits."
  }
}

variable "github_repository" {
  description = "GitHub repository allowed to federate into Azure, in the form <owner>/<repo>."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must look like <owner>/<repo>."
  }
}

variable "github_default_branch" {
  description = "Branch whose workflow runs may use the read-only plan identity outside of pull requests (e.g. manual plans)."
  type        = string
  default     = "master"
}

variable "environments" {
  description = "Deployment environments. Each gets a workload resource group, a state container, a deploy identity and a GitHub environment federation."
  type        = list(string)
  default     = ["dev", "prod"]
}

variable "state_storage_account_name" {
  description = "Globally unique name for the Terraform state storage account (3-24 lowercase letters/digits)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.state_storage_account_name))
    error_message = "state_storage_account_name must be 3-24 lowercase letters or digits."
  }
}

variable "access_groups" {
  description = <<-EOT
    Entra ID security groups that give people access to the workload resource groups.
    The map key becomes part of the group name (grp-<project>-<key>).
      environment        - which workload resource group the role is granted on
      role               - built-in Azure role name, e.g. Reader, Contributor
      members            - object IDs of users or groups to add (only used when the group is created here)
      existing_object_id - set this to use an existing group, such as one synced from on-premises AD
                           or managed by your identity team, instead of creating a new one
  EOT
  type = map(object({
    environment        = string
    role               = string
    description        = optional(string, "")
    members            = optional(list(string), [])
    existing_object_id = optional(string)
  }))
  default = {
    "dev-readers" = {
      environment = "dev"
      role        = "Reader"
      description = "Read-only access to dev workload resources"
    }
    "dev-contributors" = {
      environment = "dev"
      role        = "Contributor"
      description = "Hands-on access to dev workload resources"
    }
    "prod-readers" = {
      environment = "prod"
      role        = "Reader"
      description = "Read-only access to prod workload resources (changes go through the pipeline)"
    }
  }

  validation {
    condition     = alltrue([for g in var.access_groups : contains(var.environments, g.environment)])
    error_message = "Every access_groups entry must reference an environment listed in var.environments."
  }
}

variable "tags" {
  description = "Tags applied to every resource the bootstrap creates."
  type        = map(string)
  default     = {}
}
