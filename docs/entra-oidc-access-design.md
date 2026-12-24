# Design: Entra ID permissions and automated OIDC access

This document explains **how the pipeline and people get access to Azure**, why it is built this way, and how the whole setup is automated so that **no secret is ever created, stored, rotated or leaked**.

> **One exception:** the demo claims API uses a shared key (`CLAIMS_API_KEY`, a GitHub environment secret). It is an application key and gives no access to Azure. It is stored in the Terraform state of `claims-api`. The Alibaba Cloud copy also has a database password in its state, see [multi-cloud-dr.md](multi-cloud-dr.md).

For the step-by-step setup, see [azure-permissions-setup.md](azure-permissions-setup.md).

---

## 1. Design goals

| # | Goal | How it is met |
|---|---|---|
| 1 | **No long-lived credentials** | GitHub OIDC tokens are exchanged for Azure tokens at run time (workload identity federation). No client secret, certificate or storage key exists anywhere. |
| 2 | **Least privilege** | Each identity is limited to one resource group and one state container. Pipeline identities have no Entra directory or subscription rights. |
| 3 | **Separate read from write** | Pull-request plans use a read-only identity. Only apply jobs in a GitHub environment can change resources. |
| 4 | **Isolate environments** | dev and prod each have their own identity, resource group and state container. A dev credential cannot touch prod. |
| 5 | **People get access through groups only** | Access to resources is granted to Entra ID security groups, never to individual users. Joining or leaving a group is the only change needed. |
| 6 | **Everything as code** | Identities, trust, RBAC and groups are all Terraform in `bootstrap/`. They can be reviewed, repeated and audited. |

---

## 2. Why OIDC federation instead of client secrets

| | Client secret (service principal + `AZURE_CLIENT_SECRET`) | OIDC workload identity federation (this repo) |
|---|---|---|
| Credential stored in GitHub | Yes, a long-lived secret | **None**. Only non-secret IDs are stored, as variables. |
| Rotation | Manual or scripted, every 6–24 months | **Not applicable** |
| Expiry outages | Pipelines break when the secret expires | **Not applicable** |
| If leaked | Usable from anywhere until revoked | A GitHub token lasts minutes, has a fixed audience and is only accepted for a matching subject |
| Who can use it | Anyone holding the secret | Only workflow runs whose token claims match the federated credential exactly |
| Revocation | Delete the secret, then redistribute a new one | Delete the federated credential. Takes effect immediately and nothing needs redistributing. |
| Audit | Sign-ins show the SP only | Sign-ins show the SP, and the token carries the repo, ref, environment, workflow and actor |

---

## 3. Identity model

### 3.1 Managed identities instead of app registrations

The pipeline identities are **user-assigned managed identities (UAMI)**, not Entra app registrations:

| Concern | App registration | User-assigned managed identity |
|---|---|---|
| Entra directory role needed to create it | Application Developer / Cloud Application Administrator, or a tenant setting | **None**. It is an Azure resource, created with Azure RBAC. |
| Can someone add a secret or certificate later? | Yes. Any owner of the app can, which reopens the secret risk. | **No**. Managed identities cannot hold secrets. |
| Lifecycle | Separate from the resources it serves | Lives in `rg-iactest-platform`, protected by Azure RBAC and locks |
| Federated credentials | Up to 20 | Up to 20 |

This choice means the setup needs **no Entra admin consent and no Graph API permissions**. Entra directory rights are needed only for the optional group creation in §5.

### 3.2 The identities

| Identity | Used by | Federated subject (exact match) | Can do |
|---|---|---|---|
| `id-iactest-plan` | PR plans and manual plans on `master` | `repo:robertncl/iac-test:pull_request`<br>`repo:robertncl/iac-test:ref:refs/heads/master` | Read dev and prod resources, read and lock state |
| `id-iactest-deploy-dev` | Apply jobs in GitHub environment `dev` | `repo:robertncl/iac-test:environment:dev` | Change `rg-iactest-dev`, write `tfstate-dev` |
| `id-iactest-deploy-prod` | Apply jobs in GitHub environment `prod` | `repo:robertncl/iac-test:environment:prod` | Change `rg-iactest-prod`, write `tfstate-prod` |

Defined in `bootstrap/identity.tf`. All credentials use issuer `https://token.actions.githubusercontent.com` and audience `api://AzureADTokenExchange`.

---

## 4. How the token exchange works

```mermaid
sequenceDiagram
    autonumber
    participant GH as GitHub Actions job<br/>(environment: prod)
    participant GHO as GitHub OIDC provider<br/>token.actions.githubusercontent.com
    participant TF as Terraform azurerm<br/>(ARM_USE_OIDC=true)
    participant ENTRA as Entra ID<br/>login.microsoftonline.com
    participant ARM as Azure Resource Manager

    Note over GH: Job waits for prod reviewers<br/>and the branch rule (GitHub environment protection)
    GH->>GHO: Request ID token (permission id-token: write)
    GHO-->>TF: JWT signed by GitHub<br/>iss, aud=api://AzureADTokenExchange<br/>sub=repo:robertncl/iac-test:environment:prod
    TF->>ENTRA: client_credentials grant<br/>client_id = AZURE_CLIENT_ID (id-iactest-deploy-prod)<br/>client_assertion = GitHub JWT
    ENTRA->>ENTRA: Check the signature with GitHub's JWKS<br/>Match iss + sub + aud to a federated credential<br/>on that identity
    ENTRA-->>TF: Azure access token (short-lived)
    TF->>ARM: Deploy with the token
    ARM->>ARM: RBAC: Contributor on rg-iactest-prod only
```

A GitHub token payload, abridged, looks like this:

```json
{
  "iss": "https://token.actions.githubusercontent.com",
  "aud": "api://AzureADTokenExchange",
  "sub": "repo:robertncl/iac-test:environment:prod",
  "repository": "robertncl/iac-test",
  "environment": "prod",
  "ref": "refs/heads/master",
  "job_workflow_ref": "robertncl/iac-test/.github/workflows/_terraform.yml@refs/heads/master",
  "actor": "some-user",
  "exp": "<minutes from now>"
}
```

### The `sub` claim is the trust boundary

Entra trusts **only** the `iss`/`sub`/`aud` triple. In GitHub the `sub` value depends on the job:

| The job… | `sub` becomes | Identity that accepts it |
|---|---|---|
| declares `environment: dev` | `…:environment:dev` | `id-iactest-deploy-dev` |
| declares `environment: prod` | `…:environment:prod` | `id-iactest-deploy-prod` |
| runs on a `pull_request` event, no environment | `…:pull_request` | `id-iactest-plan` |
| runs on `master`, no environment | `…:ref:refs/heads/master` | `id-iactest-plan` |
| any other case (another branch, a fork, another repo) | something else | **none, so sign-in fails** |

Prod credentials are therefore issued **only after GitHub has applied the `prod` environment's protection rules** (required reviewers, protected branches only). The approval gate in GitHub and the trust in Entra form one control chain.

---

## 5. Authorization model (Azure RBAC and Entra ID)

### 5.1 Scope layout

```
Tenant (Entra ID)
│   Pipeline identities: NO directory roles, NO Graph permissions
│   Groups: grp-iactest-dev-readers, grp-iactest-dev-contributors, grp-iactest-prod-readers
│
└── Subscription
    │   Pipeline identities: NO subscription-level roles
    │   Custom role definition: iactest-terraform-plan (assignable only to the workload RGs)
    │
    ├── rg-iactest-platform        (state + identities, CanNotDelete lock on state account)
    │   └── st…tfstate
    │       ├── tfstate-dev        ← deploy-dev, plan   : Storage Blob Data Contributor
    │       ├── tfstate-prod       ← deploy-prod, plan  : Storage Blob Data Contributor
    │       └── tfstate-bootstrap  ← bootstrap operator : Storage Blob Data Contributor
    │
    ├── rg-iactest-dev             ← deploy-dev: Contributor · plan: iactest-terraform-plan
    │                                dev-readers: Reader · dev-contributors: Contributor
    └── rg-iactest-prod            ← deploy-prod: Contributor · plan: iactest-terraform-plan
                                     prod-readers: Reader
```

### 5.2 Key decisions

| Decision | Reason |
|---|---|
| **Contributor on the resource group, not the subscription** | A leaked or misused deploy token can only affect one environment's resource group. It cannot create resource groups, register providers or touch other workloads. |
| **No `User Access Administrator` / `Owner` for pipelines** | Pipelines cannot grant themselves or others more access. If a deployment needs to create role assignments, add `Role Based Access Control Administrator` **with an ABAC condition** that limits which roles it can assign. |
| **Custom plan role instead of `Reader`** | `terraform plan` needs a few POST "list" actions (`storageAccounts/listKeys`, `sites/config/list`) that `Reader` lacks. The custom role adds only those, and `assignable_scopes` restricts it to the workload resource groups. |
| **One state container per environment, data-plane RBAC, shared keys off** | State can contain secrets. Entra-only access means no account key can leak, and per-container roles stop dev identities from reading prod state. |
| **Plan identity has write access to the state container** | Terraform takes a blob lease to lock state, even during plan. This is a write, but plan never changes the state contents. |
| **People → groups → roles** | Access is reviewed at group level. Joining or leaving a group needs no Terraform change. Groups can be created here or imported from AD sync or an identity team (`existing_object_id`). |
| **No Contributor group for prod** | Prod changes go only through the reviewed pipeline. Emergency access should use **PIM for Groups** (just-in-time, approved, time-limited). |

### 5.3 Entra ID directory permissions

| Principal | Entra directory role / Graph permission | Why |
|---|---|---|
| `id-iactest-plan`, `id-iactest-deploy-*` | **None** | Pipelines never read or change the directory |
| Bootstrap operator | **Groups Administrator**, only if `access_groups` creates groups | Creating security groups and setting their members |
| Bootstrap operator | none for identities or federation | UAMIs and federated credentials are Azure resources governed by Azure RBAC |
| Group owners (the operator by default) | owner of the specific group only | Can manage membership without a tenant-wide role |

---

## 6. The automated setup process

### 6.1 What is automated and what stays manual

```mermaid
flowchart TD
    A["Admin: az login<br/>(Owner on subscription)"] --> B[terraform apply in bootstrap/]
    B --> C1[Resource groups per env]
    B --> C2["State account + containers<br/>(Entra auth only)"]
    B --> C3[Managed identities]
    B --> C4["Federated credentials<br/>(GitHub ↔ Entra trust)"]
    B --> C5[RBAC + custom plan role]
    B --> C6[Entra groups + group RBAC]
    B --> D["Output: github_setup_commands"]
    D --> E["terraform output -raw github_setup_commands | bash<br/>sets 5 repo vars + AZURE_CLIENT_ID per env"]
    E --> F[Pipeline runs with zero secrets]

    style F fill:#dfd,stroke:#393
```

| Step | Automated by | Manual effort |
|---|---|---|
| Create identities and federated trust | `bootstrap/identity.tf` | none |
| Least-privilege RBAC and the custom plan role | `bootstrap/rbac.tf` | none |
| State storage with isolated, keyless access | `bootstrap/state.tf` | none |
| People-access groups and their role assignments | `bootstrap/access.tf` | add members (or list them in tfvars) |
| GitHub variables | `github_setup_commands` output, piped to `bash` | one command |
| GitHub environments and protection rules | `gh api` commands in the setup guide | one-time |
| Resource provider registration | `az provider register` loop in the setup guide | one-time per subscription |
| **Creating, storing or rotating secrets** | — | **never** |

### 6.2 Day-2 operations: all done by changing tfvars

| Task | Change | Result after `terraform apply` |
|---|---|---|
| Add an environment (e.g. `test`) | add it to `environments` | new resource group, state container, identity, federated credential and RBAC. Then run the printed `gh variable set` line for `test`. |
| Repo renamed or moved | update `github_repository` | federated subjects are rewritten. Nothing needs redistributing. |
| Default branch renamed | update `github_default_branch` | plan identity subject is updated |
| Grant a team read access to prod | add an `access_groups` entry (new or `existing_object_id`) | group and role assignment are created |
| **Revoke pipeline access immediately** | delete the federated credential (or `terraform destroy -target`) | the next token exchange fails. Nothing needs collecting or rotating. |
| Secret rotation | — | not applicable: there are no secrets |

---

## 7. Residual risks and hardening options

| Risk | Mitigation in place | Further hardening |
|---|---|---|
| Any branch in the repo can open a PR and use the **plan identity**, which can read state (possibly sensitive) | Plan identity is read-only on resources. Forks get no OIDC token. | Restrict who can push branches. Mark sensitive outputs `sensitive = true`. Keep secrets in Key Vault references, not in state. |
| Repo admins can weaken environment protection rules | Prod requires reviewers and protected branches | Org rulesets, an audit log alert on environment changes, and CODEOWNERS on `.github/workflows/` |
| A workflow in the repo could declare `environment: prod` for an unintended job | Reviewers must still approve every prod deployment | [Customize the OIDC `sub` claim](https://docs.github.com/en/actions/security-for-github-actions/security-hardening-your-deployments/about-security-hardening-with-openid-connect#customizing-the-subject-claims-for-an-organization-or-repository) to include `job_workflow_ref`, and update the subjects in `identity.tf` to match, so only `_terraform.yml` can obtain the token |
| The bootstrap itself needs a highly privileged person (Owner) | Run once, state kept in a locked container | Run it through PIM-activated Owner. Later, move it to its own pipeline with a separate, tightly gated identity. |
| Standing human access | Group-based. Prod is read-only. | PIM for Groups with approval and time limits, plus quarterly access reviews on `grp-iactest-*` |
