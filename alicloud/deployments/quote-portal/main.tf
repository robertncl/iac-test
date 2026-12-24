# Customer web app on Function Compute. It scales to zero, so a DR copy costs little.
# The primary copy runs in Azure (deployments/quote-portal).

data "alicloud_account" "current" {}

# Created by alicloud/bootstrap.
data "alicloud_cr_repos" "app" {
  namespace  = "${var.project}-${var.environment}"
  name_regex = "^quote-portal$"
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
  version = trimspace(file("${path.module}/../../../apps/quote-portal/VERSION"))
  image   = "${one(data.alicloud_cr_repos.app.repos).domain_list[0].vpc}/${local.name}/quote-portal:${local.version}"
  tags = merge(var.tags, {
    project     = var.project
    environment = var.environment
    deployment  = "quote-portal"
  })
}

resource "alicloud_log_project" "this" {
  project_name = "${local.name}-portal-${random_string.suffix.result}"
  tags         = local.tags
}

resource "alicloud_log_store" "this" {
  project_name     = alicloud_log_project.this.project_name
  logstore_name    = "function"
  retention_period = 30
}

resource "alicloud_fcv3_function" "this" {
  function_name        = "${local.name}-portal"
  description          = "Customer quote portal"
  runtime              = "custom-container"
  handler              = "index.handler" # required by the API, not used by containers
  role                 = local.app_role
  cpu                  = 0.35
  memory_size          = 512
  disk_size            = 512
  timeout              = 30
  instance_concurrency = 50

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

  environment_variables = {
    ENVIRONMENT = "${var.environment}, Alibaba Cloud"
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
  trigger_config = jsonencode({ authType = "anonymous", methods = ["GET", "HEAD", "POST"], disableURLInternet = false })
}

output "hostname" {
  description = "Set as alicloud_hostname in deployments/global-traffic."
  value       = trimsuffix(trimprefix(alicloud_fcv3_trigger.http.http_trigger[0].url_internet, "https://"), "/")
}
