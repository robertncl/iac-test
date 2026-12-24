# Runs without cloud access: terraform init -backend=false && terraform test
mock_provider "alicloud" {
  mock_data "alicloud_account" {
    defaults = { id = "1234567890" }
  }
  mock_data "alicloud_cr_repos" {
    defaults = {
      repos = [{
        name        = "app", namespace = "iactest-dev", repo_type = "PRIVATE", summary = "x", tags = []
        domain_list = [{ internal = "internal.example", public = "public.example", vpc = "vpc.example" }]
      }]
    }
  }
  mock_data "alicloud_fc_zones" {
    defaults = { zones = [{ id = "ap-southeast-1a" }] }
  }
  mock_data "alicloud_db_zones" {
    defaults = { zones = [{ id = "ap-southeast-1b", multi_zone_ids = [] }] }
  }
}

variables {
  environment      = "dev"
  vpc_cidr         = "10.120.0.0/16"
  db_instance_type = "pg.n2.2c.1m"
  api_key          = "test-key-test-key-test-key"
}

run "standby_waits_for_peer_url" {
  command = plan

  assert {
    condition     = var.role == "standby" && length(alicloud_fcv3_trigger.sync) == 0
    error_message = "Alibaba Cloud is the standby by default, and does not sync until peer_url is set."
  }
}

run "standby_syncs_from_azure" {
  command = plan
  variables {
    peer_url = "https://claims.example.com"
  }

  assert {
    condition     = length(alicloud_fcv3_trigger.sync) == 1
    error_message = "A standby with a peer must sync."
  }
}

run "promotion_stops_sync" {
  command = plan
  variables {
    role     = "primary"
    peer_url = "https://claims.example.com"
  }

  assert {
    condition     = length(alicloud_fcv3_function.sync) == 0 && length(alicloud_fcv3_trigger.sync) == 0
    error_message = "The primary must never pull changes."
  }
}
