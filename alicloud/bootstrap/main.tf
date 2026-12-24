# One-time setup of one Alibaba Cloud account, run by an account administrator.
# It mirrors ../../bootstrap for Azure: Terraform state, pipeline sign-in without
# stored keys, a container registry, and the role the apps run as.
#
# Each environment has its own account. RAM has no equivalent of a role scoped to
# an Azure resource group that covers every service used here, so the account is
# the boundary that keeps the dev pipeline out of prod.

data "alicloud_account" "current" {}

locals {
  account_id   = data.alicloud_account.current.id
  state_bucket = "${var.project}-tfstate-${var.environment}-${local.account_id}"
  lock_table   = "terraform_locks"
  tags = {
    project     = var.project
    environment = var.environment
    managed_by  = "terraform-bootstrap"
  }
}

# --- Terraform state ----------------------------------------------------------

resource "alicloud_oss_bucket" "tfstate" {
  bucket          = local.state_bucket
  redundancy_type = "ZRS"
  tags            = local.tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "alicloud_oss_bucket_public_access_block" "tfstate" {
  bucket              = alicloud_oss_bucket.tfstate.bucket
  block_public_access = true
}

resource "alicloud_oss_bucket_versioning" "tfstate" {
  bucket = alicloud_oss_bucket.tfstate.bucket
  status = "Enabled"
}

resource "alicloud_oss_bucket_server_side_encryption" "tfstate" {
  bucket        = alicloud_oss_bucket.tfstate.bucket
  sse_algorithm = "AES256"
}

resource "alicloud_ots_instance" "locks" {
  name        = "tf${var.project}${var.environment}" # 16 characters at most
  description = "Terraform state locks"
  accessed_by = "Any"
  tags        = local.tags
}

resource "alicloud_ots_table" "locks" {
  instance_name = alicloud_ots_instance.locks.name
  table_name    = local.lock_table
  time_to_live  = -1
  max_version   = 1

  primary_key {
    name = "LockID"
    type = "String"
  }
}

# --- Container registry (Personal Edition) ------------------------------------
#
# Personal Edition is free and has no SLA. For production, buy an Enterprise
# Edition instance and swap in the alicloud_cr_ee_* resources.

resource "alicloud_cr_namespace" "apps" {
  name               = "${var.project}-${var.environment}"
  auto_create        = false
  default_visibility = "PRIVATE"
}

resource "alicloud_cr_repo" "apps" {
  for_each = toset(["quote-portal", "claims-api", "policy-renewals"])

  namespace = alicloud_cr_namespace.apps.name
  name      = each.key
  summary   = "Demo insurance app ${each.key}"
  repo_type = "PRIVATE"
}

# RDS for PostgreSQL needs this role once per account.
resource "alicloud_rds_service_linked_role" "postgresql" {
  service_name = "AliyunServiceRoleForRdsPgsqlOnEcs"
}
