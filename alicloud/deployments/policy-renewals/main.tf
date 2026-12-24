# Daily renewal batch on Function Compute. Reports go to OSS.
# This is the DR copy: the schedule stays off while Azure runs the batch.

variable "schedule_enabled" {
  description = "Run on the schedule. Only one cloud may have this on, or notices are produced twice."
  type        = bool
  default     = false
}

variable "cron_expression" {
  description = "Schedule in UTC, six fields starting with seconds."
  type        = string
  default     = "0 0 2 * * *"
}

variable "renewal_window_days" {
  description = "Create notices for policies that renew within this many days."
  type        = number
  default     = 30
}

data "alicloud_account" "current" {}

# Created by alicloud/bootstrap.
data "alicloud_cr_repos" "app" {
  namespace  = "${var.project}-${var.environment}"
  name_regex = "^policy-renewals$"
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
  version = trimspace(file("${path.module}/../../../apps/policy-renewals/VERSION"))
  image   = "${one(data.alicloud_cr_repos.app.repos).domain_list[0].vpc}/${local.name}/policy-renewals:${local.version}"
  tags = merge(var.tags, {
    project     = var.project
    environment = var.environment
    deployment  = "policy-renewals"
  })
}

resource "alicloud_log_project" "this" {
  project_name = "${local.name}-renewals-${random_string.suffix.result}"
  tags         = local.tags
}

resource "alicloud_log_store" "this" {
  project_name     = alicloud_log_project.this.project_name
  logstore_name    = "function"
  retention_period = 30
}

resource "alicloud_oss_bucket" "reports" {
  bucket = "${var.project}-renewals-${var.environment}-${random_string.suffix.result}"
  tags   = local.tags
}

resource "alicloud_oss_bucket_public_access_block" "reports" {
  bucket              = alicloud_oss_bucket.reports.bucket
  block_public_access = true
}

resource "alicloud_oss_bucket_versioning" "reports" {
  bucket = alicloud_oss_bucket.reports.bucket
  status = "Enabled"
}

resource "alicloud_oss_bucket_server_side_encryption" "reports" {
  bucket        = alicloud_oss_bucket.reports.bucket
  sse_algorithm = "AES256"
}

resource "alicloud_fcv3_function" "this" {
  function_name        = "${local.name}-renewals"
  description          = "Daily policy renewal batch"
  runtime              = "custom-container"
  handler              = "index.handler" # required by the API, not used by containers
  role                 = local.app_role
  cpu                  = 0.35
  memory_size          = 512
  disk_size            = 512
  timeout              = 600
  instance_concurrency = 1

  custom_container_config {
    image = local.image
    port  = 8080
    # The image runs once and exits by default. Functions need a server that answers POST /invoke.
    entrypoint = ["python", "-m", "renewals.fc_server"]

    health_check_config {
      http_get_url          = "/healthz"
      initial_delay_seconds = 1
      period_seconds        = 3
      timeout_seconds       = 2
      failure_threshold     = 20
    }
  }

  environment_variables = {
    STORAGE_BACKEND     = "oss"
    OSS_BUCKET          = alicloud_oss_bucket.reports.bucket
    OSS_REGION          = var.region
    RENEWAL_WINDOW_DAYS = tostring(var.renewal_window_days)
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

resource "alicloud_fcv3_trigger" "daily" {
  function_name  = alicloud_fcv3_function.this.function_name
  trigger_name   = "daily"
  trigger_type   = "timer"
  qualifier      = "LATEST"
  trigger_config = jsonencode({ cronExpression = var.cron_expression, enable = var.schedule_enabled, payload = "" })
}

output "function_name" {
  value = alicloud_fcv3_function.this.function_name
}

output "reports_bucket" {
  value = alicloud_oss_bucket.reports.bucket
}
