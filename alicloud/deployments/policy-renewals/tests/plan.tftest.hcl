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
  environment = "dev"
}

run "schedule_is_off_by_default" {
  command = plan

  assert {
    condition     = jsondecode(alicloud_fcv3_trigger.daily.trigger_config).enable == false
    error_message = "Only Azure runs the batch by default."
  }
}

run "schedule_can_be_enabled" {
  command = plan
  variables {
    schedule_enabled = true
  }

  assert {
    condition     = jsondecode(alicloud_fcv3_trigger.daily.trigger_config).enable == true
    error_message = "schedule_enabled must turn the timer on."
  }
}
