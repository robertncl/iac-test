# iac-test

Sample infrastructure-as-code repository: three demo insurance apps that run on Azure with disaster recovery on Alibaba Cloud, Terraform deployments, a GitHub Actions pipeline, and a bootstrap that sets up **secretless (OIDC-federated) access** for the pipeline and **group-based access** for people.

> The cloud environments are not ready yet. Values marked `PLACEHOLDER` must be filled in. Start with **[docs/azure-permissions-setup.md](docs/azure-permissions-setup.md)**. For the reasoning behind the access model, see **[docs/entra-oidc-access-design.md](docs/entra-oidc-access-design.md)**.

## Demo insurance apps

| App | Type | Azure (primary) | Alibaba Cloud (DR) |
|---|---|---|---|
| `quote-portal` | Customer web app | App Service | Function Compute |
| `claims-api` | REST API and database | Container Apps, PostgreSQL | Function Compute, RDS |
| `policy-renewals` | Daily batch job | Container Apps Job, Blob Storage | Function Compute, OSS |

Azure Front Door sends traffic to Azure and fails over to Alibaba Cloud. The portal can also be load-balanced across both. Try the apps locally with **[apps/README.md](apps/README.md)**. See **[docs/multi-cloud-dr.md](docs/multi-cloud-dr.md)** for the design and failover runbook, and **[docs/alicloud-setup.md](docs/alicloud-setup.md)** to set up Alibaba Cloud.

## Layout

```
apps/                       The demo apps, one container image each

bootstrap/                  One-time setup, run by an admin (Owner on the subscription)
  main.tf                   Platform and per-environment workload resource groups
  state.tf                  Terraform state storage (Entra ID auth only, one container per env)
  identity.tf               Managed identities and GitHub OIDC federated credentials
  rbac.tf                   Least-privilege role assignments and the custom plan role
  apps.tf                   Container registry and runtime identity for the apps
  access.tf                 Entra ID groups and RBAC for people
  outputs.tf                Includes ready-to-run `gh variable set` commands

deployments/                Azure. Each folder is deployed independently (its own state file)
  quote-portal/, claims-api/, policy-renewals/
  global-traffic/           Front Door: failover or load balancing across both clouds
  network/                  VNet, subnets, NSG
  storage-account/          Hardened StorageV2 account and private containers
  web-app/                  Linux App Service, Log Analytics and App Insights
    environments/dev.tfvars
    environments/prod.tfvars

alicloud/
  bootstrap/                One-time setup of each Alibaba Cloud account
  deployments/              The same three apps for DR

.github/workflows/
  validate.yml              App tests, local failover and Terraform tests, without cloud access
  deploy-alicloud.yml       Same flow as deploy.yml, for alicloud/deployments/
  deploy.yml                PR → plan · push to master → apply dev → (approval) → apply prod
  _terraform.yml            Reusable init/plan/apply job for one deployment and environment

docs/azure-permissions-setup.md   The permission and setup steps for the end-to-end flow
docs/entra-oidc-access-design.md  Design: Entra ID permissions, OIDC trust, automation and secret elimination
```

## Pipeline flow

Azure flow (`deploy.yml`). Alibaba Cloud (`deploy-alicloud.yml`) works the same way with RAM roles, and is skipped until `ALICLOUD_ENABLED` is `true`. A change under `apps/<name>/` deploys the deployment with that name.

| Trigger | What runs | Azure identity |
|---|---|---|
| Pull request to `master` | `plan` for each changed deployment × {dev, prod} | `id-iactest-plan` (read-only) |
| Push to `master` | `apply` to dev, then prod after environment approval | `id-iactest-deploy-<env>` (Contributor on its RG only) |
| Manual (`workflow_dispatch`) | plan or apply one deployment, or all, to one environment | as above |

## Quick start

```bash
# 1. One-time bootstrap (see docs for required permissions)
cd bootstrap && cp terraform.tfvars.example terraform.tfvars   # fill in placeholders
terraform init && terraform apply
terraform output -raw github_setup_commands | bash             # set GitHub variables

# 2. Local validation of any deployment (no Azure access needed)
cd ../deployments/web-app
terraform init -backend=false && terraform validate
```
