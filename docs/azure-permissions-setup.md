# Azure permissions setup for end-to-end deployment

These are the one-time steps that give the GitHub Actions pipeline access to Azure through **OIDC workload identity federation**, with no client secrets, and give people access through **Entra ID groups**.

> For *why* it is designed this way, see [entra-oidc-access-design.md](entra-oidc-access-design.md).

> **Status:** the Azure environment is not ready yet. Every value marked `PLACEHOLDER` (here, in `bootstrap/terraform.tfvars.example` and in `deployments/*/environments/*.tfvars`) has to be replaced before the first run.

---

## 1. How it fits together

```mermaid
flowchart LR
  subgraph GitHub["GitHub: robertncl/iac-test"]
    PR[Pull request] -->|plan job, no environment| T1["OIDC token<br/>sub = repo:…:pull_request"]
    M[Push to master] -->|apply job, environment: dev| T2["OIDC token<br/>sub = repo:…:environment:dev"]
    M -->|after approval, environment: prod| T3["OIDC token<br/>sub = repo:…:environment:prod"]
  end

  subgraph Entra["Entra ID"]
    T1 --> F1[Federated credential] --> P[id-iactest-plan]
    T2 --> F2[Federated credential] --> D1[id-iactest-deploy-dev]
    T3 --> F3[Federated credential] --> D2[id-iactest-deploy-prod]
    G1[grp-iactest-dev-*]:::grp
    G2[grp-iactest-prod-readers]:::grp
  end

  subgraph Azure["Subscription"]
    RGP["rg-iactest-platform<br/>tfstate storage and identities"]
    RGD[rg-iactest-dev]
    RGPR[rg-iactest-prod]
  end

  P -- "custom plan role (read)" --> RGD & RGPR
  D1 -- Contributor --> RGD
  D2 -- Contributor --> RGPR
  P & D1 & D2 -- "Blob Data Contributor<br/>(own state container)" --> RGP
  G1 -- Reader / Contributor --> RGD
  G2 -- Reader --> RGPR
  classDef grp fill:#eef,stroke:#88a
```

### Permission matrix (created by `bootstrap/`)

| Principal | Scope | Role | Why |
|---|---|---|---|
| `id-iactest-deploy-dev` | `rg-iactest-dev` | Contributor | Create/update dev resources |
| `id-iactest-deploy-dev` | container `tfstate-dev` | Storage Blob Data Contributor | Read/write/lock dev state |
| `id-iactest-deploy-prod` | `rg-iactest-prod` | Contributor | Create/update prod resources |
| `id-iactest-deploy-prod` | container `tfstate-prod` | Storage Blob Data Contributor | Read/write/lock prod state |
| `id-iactest-plan` | `rg-iactest-dev`, `rg-iactest-prod` | `iactest-terraform-plan` (custom: `*/read` plus the list actions azurerm needs) | `terraform plan` on PRs |
| `id-iactest-plan` | containers `tfstate-dev`, `tfstate-prod` | Storage Blob Data Contributor | Read state and take the plan lock |
| `id-iactest-app-<env>` | registry `criactest<env>…` | AcrPull | The apps in `apps/` pull their images |
| `id-iactest-app-<env>` | `rg-iactest-<env>` | Storage Blob Data Contributor | `policy-renewals` writes its reports |
| Bootstrap operator | container `tfstate-bootstrap` | Storage Blob Data Contributor | Move bootstrap state off the local disk |
| `grp-iactest-dev-readers` | `rg-iactest-dev` | Reader | People: view dev |
| `grp-iactest-dev-contributors` | `rg-iactest-dev` | Contributor | People: hands-on dev |
| `grp-iactest-prod-readers` | `rg-iactest-prod` | Reader | People: view prod (changes only through the pipeline) |

### Federated credentials (trust between GitHub and Entra)

| Identity | Issuer | Subject | Audience |
|---|---|---|---|
| `id-iactest-deploy-dev` | `https://token.actions.githubusercontent.com` | `repo:robertncl/iac-test:environment:dev` | `api://AzureADTokenExchange` |
| `id-iactest-deploy-prod` | same | `repo:robertncl/iac-test:environment:prod` | same |
| `id-iactest-plan` | same | `repo:robertncl/iac-test:pull_request` | same |
| `id-iactest-plan` | same | `repo:robertncl/iac-test:ref:refs/heads/master` | same |

The subject must match **exactly**. Renaming the repo, the environments or the default branch breaks sign-in until the bootstrap is re-applied with the new values.

---

## 2. Prerequisites: what the person running the bootstrap needs

Run the bootstrap once, as a person (not the pipeline), with these rights:

| Where | Minimum role | Needed for |
|---|---|---|
| Azure subscription `PLACEHOLDER-SUBSCRIPTION-ID` | **Owner**, or **Contributor** + **User Access Administrator** | Creating resource groups, storage, managed identities, the custom role definition, role assignments and the management lock |
| Entra ID tenant `PLACEHOLDER-TENANT-ID` | **Groups Administrator**, or the tenant setting that lets users create security groups | Creating the `grp-iactest-*` groups. Not needed if every `access_groups` entry uses `existing_object_id`. |
| Entra ID | none | Managed identities and federated credentials are Azure resources, so no directory role is needed for them |
| GitHub repo `robertncl/iac-test` | **Admin** | Creating environments, protection rules and variables |

Local tools: Azure CLI (`az`) ≥ 2.60, Terraform ≥ 1.9, GitHub CLI (`gh`) ≥ 2.40.

---

## 3. Step by step

### Step 1: Sign in and select the subscription

```bash
az login --tenant <PLACEHOLDER-TENANT-ID>
az account set --subscription <PLACEHOLDER-SUBSCRIPTION-ID>
az account show --query "{tenant:tenantId, sub:id, user:user.name}" -o table
```

### Step 2: Register resource providers (one time per subscription)

Pipeline identities only have rights on their resource group, so they **cannot** register providers, and the deployments set `resource_provider_registrations = "none"`. Register them once as the operator:

```bash
for ns in Microsoft.ManagedIdentity Microsoft.Storage Microsoft.Network \
          Microsoft.Web Microsoft.OperationalInsights Microsoft.Insights \
          Microsoft.ContainerRegistry Microsoft.App Microsoft.DBforPostgreSQL Microsoft.Cdn; do
  az provider register --namespace "$ns"
done

# Wait until all of them show "Registered"
az provider list --query "[?contains('Microsoft.ManagedIdentity Microsoft.Storage Microsoft.Network Microsoft.Web Microsoft.OperationalInsights Microsoft.Insights Microsoft.ContainerRegistry Microsoft.App Microsoft.DBforPostgreSQL Microsoft.Cdn', namespace)].{ns:namespace, state:registrationState}" -o table
```

When you add a deployment that uses a new service (for example Key Vault or SQL), register its namespace here first.

### Step 3: Configure and run the bootstrap

```bash
cd bootstrap
cp terraform.tfvars.example terraform.tfvars   # git-ignored
# Edit terraform.tfvars and replace every PLACEHOLDER:
#   tenant_id, subscription_id, location, state_storage_account_name (globally unique),
#   access_groups members (user object IDs), tags

terraform init
terraform plan -out bootstrap.tfplan
terraform apply bootstrap.tfplan
```

To find a user's object ID for `access_groups.members`:

```bash
az ad user show --id someone@PLACEHOLDER-DOMAIN.com --query id -o tsv
```

### Step 4: Move the bootstrap state into Azure (recommended)

The first apply writes `terraform.tfstate` to your machine. Move it into the storage account it just created:

1. In `bootstrap/versions.tf`, uncomment the `backend "azurerm"` block and set `resource_group_name` and `storage_account_name` from `terraform output`.
2. Wait 1–2 minutes for the operator's new role assignment to take effect.
3. Run:

   ```bash
   terraform init -migrate-state
   rm terraform.tfstate terraform.tfstate.backup   # after confirming the migration worked
   ```

### Step 5: Create the GitHub environments and protection rules

```bash
REPO=robertncl/iac-test

# Create the environments
gh api -X PUT "repos/$REPO/environments/dev"
gh api -X PUT "repos/$REPO/environments/prod" \
  -F "reviewers[][type]=User" -F "reviewers[][id]=$(gh api users/<PLACEHOLDER-APPROVER-LOGIN> --jq .id)" \
  -F "deployment_branch_policy[protected_branches]=true" \
  -F "deployment_branch_policy[custom_branch_policies]=false"
```

In the UI the same settings are under **Settings → Environments**:

| Environment | Required reviewers | Deployment branches |
|---|---|---|
| `dev` | none (optional) | `master` only (recommended) |
| `prod` | **at least 1 approver** | **Protected branches only** |

These rules are the main control. Azure only issues a prod token to a job that GitHub has allowed to run in the `prod` environment.

### Step 6: Set the GitHub variables

The bootstrap prints ready-to-run commands:

```bash
cd bootstrap
terraform output -raw github_setup_commands | bash
```

That sets the following (these are identifiers, **not secrets**, so they are GitHub *variables*):

| Level | Variable | Value |
|---|---|---|
| Repository | `AZURE_TENANT_ID` | tenant ID |
| Repository | `AZURE_SUBSCRIPTION_ID` | subscription ID |
| Repository | `AZURE_PLAN_CLIENT_ID` | client ID of `id-iactest-plan` |
| Repository | `TFSTATE_RESOURCE_GROUP` | `rg-iactest-platform` |
| Repository | `TFSTATE_STORAGE_ACCOUNT` | state storage account name |
| Environment `dev` | `AZURE_CLIENT_ID` | client ID of `id-iactest-deploy-dev` |
| Environment `prod` | `AZURE_CLIENT_ID` | client ID of `id-iactest-deploy-prod` |

**Azure sign-in needs no GitHub secrets.** The one secret is the key for the demo claims API, set per environment:

```bash
openssl rand -hex 32 | gh secret set CLAIMS_API_KEY --env dev
```

### Step 7: Protect the default branch

**Settings → Branches → Add rule for `master`:**

- Require a pull request before merging, with at least 1 approval.
- Require the status checks `plan …` to pass.
- Block force pushes.

Branch protection matters because anyone who can push to `master` triggers a dev apply, and the plan identity can read state, which may contain sensitive values. Only trusted contributors should be able to create branches. GitHub does not issue OIDC tokens to pull requests from forks.

### Step 8: Fill in the deployment placeholders

Check `deployments/*/environments/{dev,prod}.tfvars`:

- `resource_group_name` must match the bootstrap output `workload_resource_groups`.
- `network`: set `address_space` to ranges from your IP plan.
- `claims-api`: set `address_space` as well. It has its own VNet.
- `global-traffic`: set the host names after the apps exist ([multi-cloud-dr.md](multi-cloud-dr.md#first-time-order)).
- `web-app` / `storage-account`: review the SKUs and replication settings.

### Step 9: Verify end to end

1. **Actions → deploy → Run workflow**: `deployment=all`, `environment=dev`, `action=plan`. This tests the plan identity, state access and the RBAC read path.
2. Open a PR that changes something under `deployments/`. The plan jobs should pass for dev and prod.
3. Merge. `apply-dev` runs, then `apply-prod` waits for approval. Approve it and confirm the resources exist:

   ```bash
   az resource list -g rg-iactest-dev -o table
   ```

### Step 10: Give people access

Add people to the groups in Entra ID (portal, `az ad group member add`, or `access_groups.members` followed by a bootstrap apply):

```bash
az ad group member add --group grp-iactest-dev-contributors --member-id <PLACEHOLDER-USER-OBJECT-ID>
```

Recommendations:

- Use **Entra PIM for Groups** to make prod access just-in-time, with approval and a time limit, instead of a standing assignment.
- If identities are federated from another IdP or synced from AD, point `access_groups.*.existing_object_id` at the synced groups instead of creating new ones.
- Do not give people Contributor on prod. Changes go through the pipeline.

---

## 4. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `AADSTS70021: No matching federated identity record found` | The token subject does not match a federated credential. Check the repo name, environment name, branch name and event type. A manual *plan* only works from `master`, and a job using `environment:` must use the deploy identity. |
| `AADSTS700016` / `Identity not found` | `AZURE_CLIENT_ID` or `AZURE_PLAN_CLIENT_ID` is wrong or empty. Re-run step 6. |
| `AuthorizationFailed … Microsoft.Resources/subscriptions/providers/register` | The provider is not registered. Do step 2 for that namespace. |
| `403 AuthorizationPermissionMismatch` on the `.tfstate` blob | The role assignment is still propagating (wait up to 10 minutes), or the identity is targeting another environment's container. |
| Plan fails with `listKeys` or `config/list` `AuthorizationFailed` | A new resource type needs another list action. Add it to `azurerm_role_definition.terraform_plan` in `bootstrap/rbac.tf` and re-apply. |
| `apply-prod` never starts | It waits for a reviewer to approve the `prod` environment. Check the run page. |
| Storage account / web app name already taken | Names are globally unique. A random suffix is added, but delete stale state or adjust `project`. |

---

## 5. Extending

- **New deployment:** copy a folder under `deployments/`, change the `key` comment in `versions.tf`, and add `environments/<env>.tfvars`. The pipeline finds it automatically. If its resource type needs new list actions during plan, extend the custom role.
- **New environment (for example `test`):** add it to `environments` in `terraform.tfvars`, apply the bootstrap, create the GitHub environment, set its `AZURE_CLIENT_ID`, add `<env>.tfvars` files, and add it to the plan matrix and apply stages in `.github/workflows/deploy.yml`.
- **Separate subscription per environment:** run the bootstrap once per subscription (one state file each), or extend it with a provider alias per subscription. Then set `AZURE_SUBSCRIPTION_ID` as an *environment* variable instead of a repository variable.
- **Deployments that create role assignments** (for example granting the web app's identity access to storage): the deploy identity needs `Role Based Access Control Administrator` on its resource group, ideally with an ABAC condition that limits which roles it can assign.
