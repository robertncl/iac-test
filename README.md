# iac-test

Sample Azure infrastructure-as-code repository: Terraform deployments, a GitHub Actions pipeline, and a bootstrap that sets up **secretless (OIDC-federated) access** for the pipeline and **group-based access** for people.

> The Azure environment is not ready yet. Values marked `PLACEHOLDER` must be filled in. Start with **[docs/azure-permissions-setup.md](docs/azure-permissions-setup.md)**. For the reasoning behind the access model, see **[docs/entra-oidc-access-design.md](docs/entra-oidc-access-design.md)**.

## Layout

```
bootstrap/                  One-time setup, run by an admin (Owner on the subscription)
  main.tf                   Platform and per-environment workload resource groups
  state.tf                  Terraform state storage (Entra ID auth only, one container per env)
  identity.tf               Managed identities and GitHub OIDC federated credentials
  rbac.tf                   Least-privilege role assignments and the custom plan role
  access.tf                 Entra ID groups and RBAC for people
  outputs.tf                Includes ready-to-run `gh variable set` commands

deployments/                Each folder is deployed independently (its own state file)
  network/                  VNet, subnets, NSG
  storage-account/          Hardened StorageV2 account and private containers
  web-app/                  Linux App Service, Log Analytics and App Insights
    environments/dev.tfvars
    environments/prod.tfvars

.github/workflows/
  deploy.yml                PR → plan · push to master → apply dev → (approval) → apply prod
  _terraform.yml            Reusable init/plan/apply job for one deployment and environment

docs/azure-permissions-setup.md   The permission and setup steps for the end-to-end flow
docs/entra-oidc-access-design.md  Design: Entra ID permissions, OIDC trust, automation and secret elimination
```

## Pipeline flow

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
