# --- GitHub Actions sign-in (OIDC, no stored access keys) -----------------------

# RAM checks GitHub's certificate chain against these fingerprints. If sign-in
# starts failing with a fingerprint error, GitHub has changed its certificate
# authority: apply the bootstrap again.
data "tls_certificate" "github" {
  url = "https://token.actions.githubusercontent.com"
}

resource "alicloud_ims_oidc_provider" "github" {
  oidc_provider_name = "github-actions"
  issuer_url         = "https://token.actions.githubusercontent.com"
  client_ids         = ["sts.aliyuncs.com"]
  fingerprints       = [for c in data.tls_certificate.github.certificates : upper(c.sha1_fingerprint) if c.is_ca]
}

locals {
  # Which workflow runs may assume each role.
  github_subjects = {
    deploy = ["repo:${var.github_repository}:environment:${var.environment}"]
    plan = [
      "repo:${var.github_repository}:pull_request",
      "repo:${var.github_repository}:ref:refs/heads/${var.github_default_branch}",
    ]
  }

  # Alibaba Cloud managed policies attached to each role.
  managed_policies = {
    plan = ["ReadOnlyAccess"]
    deploy = [
      "AliyunFCFullAccess",
      "AliyunRDSFullAccess",
      "AliyunOSSFullAccess",
      "AliyunLogFullAccess",
      "AliyunVPCFullAccess",
      "AliyunECSFullAccess", # security groups
      "AliyunContainerRegistryFullAccess",
    ]
    app = [
      "AliyunContainerRegistryReadOnlyAccess",
      "AliyunECSNetworkInterfaceManagementAccess", # lets functions join the VPC
    ]
  }
}

resource "alicloud_ram_role" "github" {
  for_each = local.github_subjects

  role_name            = "${var.project}-${each.key}"
  description          = "Terraform ${each.key} from GitHub Actions"
  max_session_duration = 3600

  assume_role_policy_document = jsonencode({
    Version = "1"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Federated = [alicloud_ims_oidc_provider.github.arn] }
      Condition = {
        StringEquals = {
          "oidc:iss" = [alicloud_ims_oidc_provider.github.issuer_url]
          "oidc:aud" = ["sts.aliyuncs.com"]
          "oidc:sub" = each.value
        }
      }
    }]
  })
}

resource "alicloud_ram_policy" "state" {
  policy_name = "${var.project}-tfstate"
  description = "Read and write Terraform state, and take the state lock"

  policy_document = jsonencode({
    Version = "1"
    Statement = [
      {
        Effect = "Allow"
        Action = ["oss:ListObjects", "oss:GetBucketInfo", "oss:GetObject", "oss:PutObject", "oss:DeleteObject"]
        Resource = [
          "acs:oss:*:${local.account_id}:${local.state_bucket}",
          "acs:oss:*:${local.account_id}:${local.state_bucket}/*",
        ]
      },
      {
        Effect = "Allow"
        Action = ["ots:DescribeTable", "ots:GetRow", "ots:PutRow", "ots:UpdateRow", "ots:DeleteRow"]
        Resource = [
          "acs:ots:*:${local.account_id}:instance/${alicloud_ots_instance.locks.name}/table/${local.lock_table}",
        ]
      },
    ]
  })
}

resource "alicloud_ram_role_policy_attachment" "state" {
  for_each = alicloud_ram_role.github

  role_name   = each.value.role_name
  policy_name = alicloud_ram_policy.state.policy_name
  policy_type = "Custom"
}

# --- Role the functions run as --------------------------------------------------

resource "alicloud_ram_role" "app" {
  role_name   = "${var.project}-app"
  description = "Runtime role of the demo insurance apps"

  assume_role_policy_document = jsonencode({
    Version = "1"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = ["fc.aliyuncs.com"] }
    }]
  })
}

resource "alicloud_ram_policy" "app" {
  policy_name = "${var.project}-app"
  description = "Write app logs and renewal reports"

  policy_document = jsonencode({
    Version = "1"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["log:PostLogStoreLogs"]
        Resource = ["acs:log:*:${local.account_id}:project/${var.project}-${var.environment}-*"]
      },
      {
        Effect   = "Allow"
        Action   = ["oss:PutObject"]
        Resource = ["acs:oss:*:${local.account_id}:${var.project}-renewals-${var.environment}-*"]
      },
    ]
  })
}

resource "alicloud_ram_role_policy_attachment" "app" {
  role_name   = alicloud_ram_role.app.role_name
  policy_name = alicloud_ram_policy.app.policy_name
  policy_type = "Custom"
}

resource "alicloud_ram_policy" "pass_app_role" {
  policy_name = "${var.project}-pass-app-role"
  description = "Lets the deploy role give functions the app role, and no other role"

  policy_document = jsonencode({
    Version = "1"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ram:PassRole", "ram:GetRole"]
      Resource = [alicloud_ram_role.app.arn]
    }]
  })
}

resource "alicloud_ram_role_policy_attachment" "pass_app_role" {
  role_name   = alicloud_ram_role.github["deploy"].role_name
  policy_name = alicloud_ram_policy.pass_app_role.policy_name
  policy_type = "Custom"
}

resource "alicloud_ram_role_policy_attachment" "managed" {
  for_each = merge([
    for role, policies in local.managed_policies : { for p in policies : "${role}/${p}" => { role = role, policy = p } }
  ]...)

  role_name   = each.value.role == "app" ? alicloud_ram_role.app.role_name : alicloud_ram_role.github[each.value.role].role_name
  policy_name = each.value.policy
  policy_type = "System"
}
