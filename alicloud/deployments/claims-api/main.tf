# Claims API on Function Compute with a private RDS PostgreSQL instance.
# This is the standby for deployments/claims-api in Azure: it serves reads, and a
# timer copies changes from the primary every minute.
# To change roles, follow docs/multi-cloud-dr.md.

variable "vpc_cidr" {
  description = "VPC address space. Must not overlap the Azure VNets if you ever connect the two."
  type        = string
}

variable "role" {
  description = "standby (read-only, pulls changes from peer_url) or primary (reads and writes)."
  type        = string
  default     = "standby"

  validation {
    condition     = contains(["primary", "standby"], var.role)
    error_message = "role must be primary or standby."
  }
}

variable "peer_url" {
  description = "Base URL of the claims API in Azure. The timer runs only once this is set."
  type        = string
  default     = null

  validation {
    condition     = var.peer_url == null || can(regex("^https://", var.peer_url))
    error_message = "peer_url must start with https://."
  }
}

variable "sync_full" {
  description = "Re-read every claim on each sync. Turn on briefly after a failback (docs/multi-cloud-dr.md)."
  type        = bool
  default     = false
}

variable "api_key" {
  description = "Key that clients send in X-API-Key. Must be the same in both clouds."
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.api_key) >= 24
    error_message = "api_key must be at least 24 characters. The pipeline reads it from the CLAIMS_API_KEY secret."
  }
}

variable "db_category" {
  description = "RDS edition: Basic (single node) or HighAvailability."
  type        = string
  default     = "Basic"
}

variable "db_instance_type" {
  description = "RDS instance class. It must be sold in the region for the chosen edition."
  type        = string
}

variable "db_deletion_protection" {
  description = "Stop the RDS instance from being deleted."
  type        = bool
  default     = false
}

data "alicloud_account" "current" {}

# Created by alicloud/bootstrap.
data "alicloud_cr_repos" "app" {
  namespace  = "${var.project}-${var.environment}"
  name_regex = "^claims-api$"
}

resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

locals {
  name     = "${var.project}-${var.environment}"
  app_role = "acs:ram::${data.alicloud_account.current.id}:role/${var.project}-app"
  # The pipeline publishes the image under this version before it runs terraform apply.
  version = trimspace(file("${path.module}/../../../apps/claims-api/VERSION"))
  image   = "${one(data.alicloud_cr_repos.app.repos).domain_list[0].vpc}/${local.name}/claims-api:${local.version}"
  tags = merge(var.tags, {
    project     = var.project
    environment = var.environment
    deployment  = "claims-api"
  })
}

resource "alicloud_log_project" "this" {
  project_name = "${local.name}-claims-${random_string.suffix.result}"
  tags         = local.tags
}

resource "alicloud_log_store" "this" {
  project_name     = alicloud_log_project.this.project_name
  logstore_name    = "function"
  retention_period = 30
}

# --- Network ----------------------------------------------------------------

data "alicloud_fc_zones" "available" {}

data "alicloud_db_zones" "available" {
  engine                   = "PostgreSQL"
  engine_version           = "17.0"
  instance_charge_type     = "PostPaid"
  category                 = var.db_category
  db_instance_storage_type = "cloud_essd"
}

resource "alicloud_vpc" "this" {
  vpc_name   = "vpc-${local.name}-claims"
  cidr_block = var.vpc_cidr
  tags       = local.tags
}

resource "alicloud_vswitch" "functions" {
  vswitch_name = "vsw-${local.name}-functions"
  vpc_id       = alicloud_vpc.this.id
  cidr_block   = cidrsubnet(var.vpc_cidr, 8, 1)
  zone_id      = data.alicloud_fc_zones.available.zones[0].id
  tags         = local.tags

  lifecycle {
    ignore_changes = [zone_id] # a reordered zone list must not replace the network
  }
}

resource "alicloud_vswitch" "database" {
  vswitch_name = "vsw-${local.name}-database"
  vpc_id       = alicloud_vpc.this.id
  cidr_block   = cidrsubnet(var.vpc_cidr, 8, 2)
  zone_id      = data.alicloud_db_zones.available.zones[0].id
  tags         = local.tags

  lifecycle {
    ignore_changes = [zone_id]
  }
}

# Functions only make outbound connections, so there are no inbound rules.
resource "alicloud_security_group" "functions" {
  security_group_name = "sg-${local.name}-claims"
  vpc_id              = alicloud_vpc.this.id
  tags                = local.tags
}

# --- Database (VPC only) --------------------------------------------------------

resource "alicloud_db_instance" "this" {
  instance_name            = "rds-${local.name}-claims"
  engine                   = "PostgreSQL"
  engine_version           = "17.0"
  category                 = var.db_category
  instance_type            = var.db_instance_type
  instance_charge_type     = "Postpaid"
  db_instance_storage_type = "cloud_essd"
  instance_storage         = 20
  vswitch_id               = alicloud_vswitch.database.id
  security_ips             = [alicloud_vswitch.functions.cidr_block]
  ssl_action               = "Open"
  deletion_protection      = var.db_deletion_protection
  tags                     = local.tags
}

# Unlike Azure, there is no token-based sign-in here, so the password is in the
# Terraform state (encrypted, private bucket) and in the function configuration.
resource "random_password" "database" {
  length           = 28
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "_-+="
}

resource "alicloud_rds_account" "claims" {
  db_instance_id   = alicloud_db_instance.this.id
  account_name     = "claims_app"
  account_password = random_password.database.result
  account_type     = "Normal"
}

resource "alicloud_db_database" "claims" {
  instance_id       = alicloud_db_instance.this.id
  data_base_name    = "claims"
  character_set     = "UTF8,C,en_US.utf8"
  account_name      = alicloud_rds_account.claims.account_name
  account_privilege = "DBOwner"
}

# --- API ------------------------------------------------------------------------

locals {
  function_environment = {
    ROLE        = var.role
    PEER_URL    = coalesce(var.peer_url, "none")
    API_KEY     = var.api_key
    DB_AUTH     = "password"
    DB_HOST     = alicloud_db_instance.this.connection_string
    DB_PORT     = alicloud_db_instance.this.port
    DB_NAME     = alicloud_db_database.claims.data_base_name
    DB_USER     = alicloud_rds_account.claims.account_name
    DB_PASSWORD = random_password.database.result
  }
}

resource "alicloud_fcv3_function" "this" {
  function_name        = "${local.name}-claims"
  description          = "Claims API"
  runtime              = "custom-container"
  handler              = "index.handler" # required by the API, not used by containers
  role                 = local.app_role
  cpu                  = 0.35
  memory_size          = 512
  disk_size            = 512
  timeout              = 30
  instance_concurrency = 20

  custom_container_config {
    image = local.image
    port  = 8080

    health_check_config {
      http_get_url          = "/healthz"
      initial_delay_seconds = 1
      period_seconds        = 3
      timeout_seconds       = 2
      failure_threshold     = 20
    }
  }

  environment_variables = local.function_environment

  internet_access = true

  vpc_config {
    vpc_id            = alicloud_vpc.this.id
    vswitch_ids       = [alicloud_vswitch.functions.id]
    security_group_id = alicloud_security_group.functions.id
  }

  log_config {
    project                 = alicloud_log_project.this.project_name
    logstore                = alicloud_log_store.this.logstore_name
    enable_request_metrics  = true
    enable_instance_metrics = true
    log_begin_rule          = "None"
  }

  tags = local.tags
}

# Public HTTPS address on fcapp.run. Front Door in Azure sends traffic here.
resource "alicloud_fcv3_trigger" "http" {
  function_name  = alicloud_fcv3_function.this.function_name
  trigger_name   = "http"
  trigger_type   = "http"
  qualifier      = "LATEST"
  trigger_config = jsonencode({ authType = "anonymous", methods = ["GET", "POST"], disableURLInternet = false })
}

output "hostname" {
  description = "Set as alicloud_hostname in deployments/global-traffic."
  value       = trimsuffix(trimprefix(alicloud_fcv3_trigger.http.http_trigger[0].url_internet, "https://"), "/")
}

# --- Sync from the primary (standby only) -----------------------------------------
#
# A second function from the same image. It has no HTTP trigger, so its /invoke
# route cannot be reached from the internet.

locals {
  sync_enabled = var.role == "standby" && var.peer_url != null
}

resource "alicloud_fcv3_function" "sync" {
  count = local.sync_enabled ? 1 : 0

  function_name        = "${local.name}-claims-sync"
  description          = "Copies claim changes from the primary cloud"
  runtime              = "custom-container"
  handler              = "index.handler" # required by the API, not used by containers
  role                 = local.app_role
  cpu                  = 0.35
  memory_size          = 512
  disk_size            = 512
  timeout              = 300
  instance_concurrency = 1

  custom_container_config {
    image = local.image
    port  = 8080

    health_check_config {
      http_get_url          = "/healthz"
      initial_delay_seconds = 1
      period_seconds        = 3
      timeout_seconds       = 2
      failure_threshold     = 20
    }
  }

  environment_variables = merge(local.function_environment, { SYNC_FUNCTION = "true", SYNC_FULL = tostring(var.sync_full) })

  internet_access = true

  vpc_config {
    vpc_id            = alicloud_vpc.this.id
    vswitch_ids       = [alicloud_vswitch.functions.id]
    security_group_id = alicloud_security_group.functions.id
  }

  log_config {
    project                 = alicloud_log_project.this.project_name
    logstore                = alicloud_log_store.this.logstore_name
    enable_request_metrics  = true
    enable_instance_metrics = true
    log_begin_rule          = "None"
  }

  tags = local.tags
}

resource "alicloud_fcv3_trigger" "sync" {
  count = local.sync_enabled ? 1 : 0

  function_name  = alicloud_fcv3_function.sync[0].function_name
  trigger_name   = "every-minute"
  trigger_type   = "timer"
  qualifier      = "LATEST"
  trigger_config = jsonencode({ cronExpression = "@every 1m", enable = true, payload = "" })
}

output "role" {
  value = var.role
}
