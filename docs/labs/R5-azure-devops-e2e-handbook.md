# R5 — Azure DevOps / Terraform End-to-End Handbook

> Monteiro Financial Services | Platform Engineering | 2026-12-16
> Living study guide: Portuguese explanations, English terminology and interview practice.
> Status: 7/11 validation milestones; 21/25 checkpoints, 4/4 reinforcement. Real Apply pending.

## 1. Navigation and scope

- [Azure DevOps refresher](../azure-devops-refresher.md)
- [Knowledge checkpoints — questions, answers and evidence](../knowledge-checkpoints/R5.5-knowledge-checkpoints.md)
- [Platform architecture](../HOW-IT-WORKS.md)
- [Current lab pipeline](../../azure-pipelines.yml)
- [Runtime configuration generator](../../scripts/ci-write-runtime.sh)
- [Foundation Terraform](../../infra/terraform/10-foundation/)

This guide covers the R5 lab, not a claim that the entire R1–R8 platform is deployed. Preserve existing state and infrastructure. Do not bootstrap, destroy, migrate state or apply merely to repeat the lab.

## 2. Architecture and mental model

```mermaid
flowchart TD
 G[GitHub repository] --> P[Azure DevOps Plan stage]
 V[Variable group] --> P
 P --> S[ARM Service Connection WIF]
 S --> E[Microsoft Entra token exchange]
 E --> R[Azure RBAC]
 R --> B[Blob remote state and lease]
 R --> I[Azure foundation resources]
 P --> A[Saved plan artifact]
 A --> C[Environment lab approval]
 C --> D[Apply simulation]
 C --> X[Rejected: deployment blocked]
```

Organization contains projects; project contains pipelines, Library, Environments and Service Connections. Stage is a lifecycle boundary; job is an execution unit; step is a task/script. Hosted agents are ephemeral: files and shell exports do not automatically survive jobs. Environment is a logical governance resource, not a VNet or VM. Service Connection establishes identity; RBAC grants authorization; network controls govern reachability.

| GitHub Actions (R4) | Azure DevOps (R5) |
|---|---|
| Workflow | Pipeline |
| Runner | Agent |
| Action | Task |
| azure/login OIDC | ARM Service Connection WIF |
| Repository variables | Variable group |
| Environment reviewers | Environment Approvals and Checks |
| upload/download artifact | Publish/DownloadPipelineArtifact |

## 3. Prerequisites and lab inventory

| Item | Lab value |
|---|---|
| Project | Pipeline Evolution |
| Pipeline | edymonte.azure-enterprise-platform |
| Branch | feature/r5-azure-devops-pipeline |
| YAML | azure-pipelines.yml |
| Agent | ubuntu-latest |
| Terraform | 1.12.2 |
| Provider observed | AzureRM 4.81.0 |
| Service Connection | sc-azure-terraform-wif |
| Variable group | vg-terraform-lab |
| Environment | lab |
| State resource group | rg-mfs-tfstate |
| State account | stmfstfstate9qsny |
| Container / key | tfstate / 10-foundation.tfstate |
| Artifact | reviewed-tfplan-10-foundation |

Names are lab references, not universal defaults. Verify subscription and tenant before every operation. Do not expose tokens, state, plan files or sensitive variable values.

### Safe local preparation (Git Bash)

```bash
cd /c/Projects/azure-enterprise-platform-r5
git status --short --branch
git fetch origin
git pull --ff-only origin feature/r5-azure-devops-pipeline
```

If the worktree has changes or pull fails, stop and inspect; never reset or force push to resolve automatically. For a new machine, clone and check out the branch instead. Existing layers 05, 10 and 20 were reported deployed in the study sessions; verify actual Azure state independently before changing anything.

## 4. Configure Azure DevOps — guided reproduction

1. Open project Pipeline Evolution. Confirm hosted parallelism or an authorized agent pool.
2. Project settings > Service connections > New > Azure Resource Manager > Workload identity federation. Automatic app registration was used in this lab. For a new isolated lab choose the intended subscription and minimum viable scope; do not recreate the existing connection.
3. Restrict pipeline permissions to the intended pipeline. Inspect user roles and inherited administrators.
4. Pipelines > Library > variable group vg-terraform-lab. Configure TF_STATE_RG, TF_STATE_SA, ALERT_EMAIL, NAME_SUFFIX, OPERATOR_IP_RANGES (JSON array; [] if appropriate). Authorize the intended pipeline only.
5. Pipelines > New pipeline > GitHub > existing YAML file > azure-pipelines.yml on the feature branch. Existing pipeline should be reused. Trigger and PR are disabled in the current lab; run manually.
6. Pipelines > Environments > lab (resource type None). Approvals and checks > Approvals. Lab approver Edilson Platform, timeout one hour, self-approval enabled for training only. Production requires independent reviewers and restricted administrators.
7. Authorize resource consumption only after confirming the resource and pipeline. Authorization is not approval of a specific deployment.

## 5. OIDC and identity

AzureCLI@2 authenticates via the service connection. addSpnToEnvironment exposes servicePrincipalId, tenantId and idToken for the WIF connection. Terraform uses these in the same task:

| Variable | Meaning |
|---|---|
| ARM_CLIENT_ID | Application/client ID |
| ARM_TENANT_ID | Entra tenant |
| ARM_SUBSCRIPTION_ID | Target subscription |
| ARM_OIDC_TOKEN | Federated assertion; never log |
| ARM_USE_OIDC | Select OIDC authentication |
| ARM_USE_AZUREAD | Entra authentication for AzureRM backend |

Entra compares issuer, subject and audience with the federated identity credential. Audience observed: api://AzureADTokenExchange. The lab uses an explicit subject containing stable identifiers; inspect the actual connection rather than assuming legacy sc:// syntax. App registration showed zero certificates, zero secrets and one federated credential. Visual comparison was performed; full automated comparison and a fresh negative token test were not performed.

Application ID identifies the application for authentication; enterprise application/service principal Object ID is used for RBAC principal_id. App registration Object ID is a different identifier.

### Read-only diagnostics (authorized Azure CLI session)

```bash
az account show --query '{subscription:id,tenant:tenantId}' -o json
az ad sp show --id "$APP_CLIENT_ID" --query '{appId:appId,principalId:id}' -o json
az role assignment list --assignee "$SP_OBJECT_ID" --all --include-inherited -o table
```

Set placeholders from the verified identity. Directory and role listing permissions may be required. Do not print token contents.

## 6. Remote state and runtime configuration

The foundation backend is partial: terraform { backend "azurerm" {} }. Runtime HCL supplies subscription, account, container and authentication; init adds the per-layer key. The generated JSON supplies input variables. State is a sensitive mapping of Terraform resources to real infrastructure; plan is a proposed transition, not state itself. Azure Blob leases provide state locking. Do not disable locking to bypass a permission issue.

Management plane Reader and data plane Storage Blob Data Contributor serve different purposes. The latter supports leases but also permits blob modification/deletion. Scope it to the necessary container; protect state from unauthorized writers. Contributor on subscription is currently broader than desired and does not itself grant Blob data access.

### Exact runtime script snapshot (blob ede9147c9b651d3a2e1192c1830ae3dfc48cc672)

```bash
#!/usr/bin/env bash
# CI equivalent of 'azp.ps1 bootstrap' outputs: writes .runtime/backend.hcl and
# .runtime/common.tfvars.json from pipeline variables (GitHub vars / ADO variable group).
set -euo pipefail

: "${ARM_SUBSCRIPTION_ID:?}" "${TF_STATE_RG:?}" "${TF_STATE_SA:?}" "${ALERT_EMAIL:?}" "${NAME_SUFFIX:?}"
OPERATOR_IP_RANGES="${OPERATOR_IP_RANGES:-[]}"   # JSON array, e.g. ["203.0.113.10/32"]

mkdir -p .runtime
cat > .runtime/backend.hcl <<EOF
subscription_id      = "${ARM_SUBSCRIPTION_ID}"
resource_group_name  = "${TF_STATE_RG}"
storage_account_name = "${TF_STATE_SA}"
container_name       = "tfstate"
use_azuread_auth     = true
use_oidc             = true
EOF

cat > .runtime/common.tfvars.json <<EOF
{
  "subscription_id": "${ARM_SUBSCRIPTION_ID}",
  "alert_email": "${ALERT_EMAIL}",
  "operator_ip_ranges": ${OPERATOR_IP_RANGES},
  "state_resource_group_name": "${TF_STATE_RG}",
  "state_storage_account_name": "${TF_STATE_SA}",
  "name_suffix": "${NAME_SUFFIX}"
}
EOF
echo "runtime files written"
```

The script expects trusted inputs; JSON/HCL escaping and input validation should be improved before accepting untrusted values. Keep .runtime and tfplan out of Git.

## 7. Exact pipeline snapshot (blob d284acaa346ffc8c58747d4190bb07000732032f)

The following is the actual repository YAML at documentation time, not a production-ready replacement. Apply is a simulation. Terraform installation checksum verification and provider lock consistency remain hardening tasks.

```yaml
trigger: none
pr: none

pool:
  vmImage: 'ubuntu-latest'

variables:
  - group: vg-terraform-lab

  - name: terraformVersion
    value: '1.12.2'

stages:
  # ==========================================
  # STAGE 01 - TERRAFORM PLAN
  # ==========================================
  - stage: Plan
    displayName: 'Terraform Plan'

    jobs:
      - job: TerraformPlan
        displayName: 'Generate Terraform Plan'

        steps:
          - bash: |
              set -euo pipefail

              curl -fsSL \
                "https://releases.hashicorp.com/terraform/$(terraformVersion)/terraform_$(terraformVersion)_linux_amd64.zip" \
                -o terraform.zip

              unzip -o terraform.zip
              sudo install terraform /usr/local/bin/terraform

              terraform version
            displayName: 'Install Terraform'

          - task: AzureCLI@2
            displayName: 'Terraform Init, Validate and Plan'
            inputs:
              azureSubscription: 'sc-azure-terraform-wif'
              scriptType: 'bash'
              scriptLocation: 'inlineScript'
              addSpnToEnvironment: true
              workingDirectory: '$(Build.SourcesDirectory)'
              inlineScript: |
                set -euo pipefail

                export ARM_CLIENT_ID="$servicePrincipalId"
                export ARM_TENANT_ID="$tenantId"
                export ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
                export ARM_OIDC_TOKEN="$idToken"
                export ARM_USE_OIDC=true
                export ARM_USE_AZUREAD=true

                echo "Generating shared runtime configuration..."

                bash scripts/ci-write-runtime.sh

                cd infra/terraform/10-foundation

                echo "Initializing Terraform Remote Backend..."

                terraform init -input=false \
                  -backend-config=../../../.runtime/backend.hcl \
                  -backend-config="key=10-foundation.tfstate"

                echo "Validating Terraform configuration..."

                terraform validate

                echo "Generating Terraform Plan..."

                terraform plan -input=false -no-color \
                  -var-file=../../../.runtime/common.tfvars.json \
                  -out=tfplan

            env:
              TF_STATE_RG: $(TF_STATE_RG)
              TF_STATE_SA: $(TF_STATE_SA)
              ALERT_EMAIL: $(ALERT_EMAIL)
              NAME_SUFFIX: $(NAME_SUFFIX)
              OPERATOR_IP_RANGES: $(OPERATOR_IP_RANGES)

          - task: PublishPipelineArtifact@1
            displayName: 'Publish Terraform Plan'
            inputs:
              targetPath: '$(Build.SourcesDirectory)/infra/terraform/10-foundation/tfplan'
              artifact: 'reviewed-tfplan-10-foundation'
              publishLocation: 'pipeline'

  
  # ==========================================
  # STAGE 02 - CONTROLLED APPLY SIMULATION
  # ==========================================
  - stage: Apply
    displayName: 'Terraform Apply - Simulation'
    dependsOn: Plan
    condition: succeeded()

    jobs:
      - deployment: TerraformApply
        displayName: 'Controlled Terraform Deployment'
        environment: 'lab'

        strategy:
          runOnce:
            deploy:
              steps:
                - checkout: none

                - download: none

                - task: DownloadPipelineArtifact@2
                  displayName: 'Download Terraform Plan'
                  inputs:
                    buildType: 'current'
                    artifactName: 'reviewed-tfplan-10-foundation'
                    targetPath: '$(Pipeline.Workspace)/terraform-plan'

                - bash: |
                    set -euo pipefail

                    PLAN_FILE="$(Pipeline.Workspace)/terraform-plan/tfplan"

                    echo "Validating downloaded Terraform Plan..."

                    test -s "$PLAN_FILE"

                    echo "Terraform Plan artifact successfully validated."
                    echo "Controlled deployment simulation completed."
                    echo "No infrastructure changes were applied."

                  displayName: 'Simulate Terraform Apply'
```

### Execution walkthrough

Plan installs Terraform, logs in via WIF, generates runtime files, initializes backend, validates configuration and saves tfplan. PublishPipelineArtifact transfers the binary across agents. Apply depends on Plan success, targets lab, waits for checks, downloads only the current run artifact and checks that the file is nonempty. This is not semantic or cryptographic validation. No terraform apply command is present.

Review the plan output before approval; do not approve solely because a stage is green. Saved plans can contain sensitive values even if terminal output masks them.

## 8. Validation evidence and practice

| Test | Expected result | Recorded evidence |
|---|---|---|
| Plan only | Init, validate, plan and artifact succeed | #20261212.1, 07b913a6 |
| Two-stage simulation | Both stages green | #20261215.1, d4da0e7d |
| Approve | Deployment job executes simulation | #20261215.2, a841e268, one check passed |
| Reject | Plan succeeds, deployment blocked | #20261215.3, e53f41ce, one check failed |
| Actual Apply | Approved saved plan applied | Pending |
| Recovery test | Restore disposable state and reconcile | Pending |

To repeat: run manually, inspect Plan logs, record source commit and artifact, approve only the simulation, verify job output; repeat and reject. Compare Pipeline History, Approvals and Checks, Environment Deployment History. A rejected run may not appear in deployment history. Preserve evidence without exposing plan contents. Recorded runs come from the study checkpoint log, not a fresh Azure DevOps API inspection.

## 9. Security inspection and production gaps

| Control | Observed / status |
|---|---|
| Environment pipeline permissions | Named pipeline authorized; inherited roles inspected |
| Service Connection permissions | Named pipeline authorized; inherited roles inspected |
| Service Connection checks | None configured at inspection |
| Azure management RBAC | ADO Contributor at subscription; excessive for production |
| Backend RBAC | ADO Blob Data Contributor directly on container |
| Blob and container soft delete | Enabled, 7 days |
| Blob versioning | Enabled, keep all versions |
| Backup / PITR | Not enabled at inspection |
| Shared Key / anonymous access | Disabled |
| Secure transfer / TLS | Required / minimum 1.2 |
| Entra portal default | Enabled; not itself an enforcement mechanism |
| Network access | Pending inspection |
| Artifact controls | Pending inspection |

These are visual observations, not a compliance certification. Existing broad privileges and shared Plan identity can permit bypass if YAML omits the protected Environment. Classic pipelines and other administrative paths require review. OIDC removes persistent credentials, not excessive authorization.

### Target design (not implemented)

Separate Plan and Apply identities. Plan receives minimum management-plane read and necessary backend access; Apply receives only required write scope, protected by its own checks. Foundation creates resources including resource groups, so determine actual required scope before reducing permissions. Protect branches, required templates where appropriate, service connections, variable groups, agent pools and artifacts. Restrict untrusted PRs from privileged execution. Enforce independent approval and serialized deployments; state locking is not a substitute for deployment governance.

## 10. Next hands-on: R5.5.4.11.3 Network Security

Open Storage Account > Security + networking > Networking. Record Public Network Access, firewall default action, allowed IPs/VNets, bypass settings, private endpoint connections and DNS. Do not change settings yet.

```bash
az storage account show -g rg-mfs-tfstate -n stmfstfstate9qsny \
  --query '{publicNetworkAccess:publicNetworkAccess,networkRuleSet:networkRuleSet,privateEndpointConnections:privateEndpointConnections[].privateLinkServiceConnectionState.status}' -o json
```

| Mode | Consequence |
|---|---|
| Public / all networks | Public reachability; auth still required |
| Public / selected networks | Firewall restricts public endpoint |
| Private endpoint | Private IP connectivity and correct DNS needed |
| Public disabled | Public endpoint access blocked |

Hosted agents generally do not have connectivity to your private VNet by default. Evaluate VNet-connected self-hosted or managed agents/runners, private DNS and routing before disabling public access. Do not assume trusted-services bypass includes CI agents. Test both R4 and R5 from intended execution networks. A valid identity does not guarantee network access.

Microchallenge: draw the path agent → DNS → endpoint → firewall/network policy → Entra/RBAC → blob. Explain where a 403 or DNS failure can occur.

## 11. Artifact Security — pending

Inspect pipeline/run permissions, artifact download access, retention, logs and branch controls. Verify same-run and same-source provenance, Terraform version, provider lock file, architecture and dependencies. Plan artifacts are sensitive. Avoid copying them to public logs or Git. A checksum can detect corruption but cannot establish trust if attacker can replace both artifact and checksum; use protected provenance and independent review. Validate the saved plan using terraform show in a controlled context; do not publish raw JSON indiscriminately.

## 12. Controlled Apply — pending, do not execute yet

Preflight: complete network and artifact review, implement and test identity separation, approve permissions, pin Terraform and providers, preserve source commit, ensure same backend and working directory, initialize with fresh WIF in Apply job, obtain approved current-run plan, serialize changes. Review plan for destructive changes and cost. If stale, regenerate and reapprove; never silently replan inside Apply.

Conceptual command only, after all gates are met:

```bash
terraform apply -input=false "$APPROVED_PLAN_PATH"
```

This is not a drop-in pipeline. The existing simulation remains unchanged. Validate no-op first if appropriate, then use an explicitly approved reversible change in an isolated lab. Verify resource state and a subsequent plan; a failed apply can leave partial changes. Do not assume automatic rollback.

## 13. Troubleshooting playbook

| Symptom | Diagnose | Safe response |
|---|---|---|
| Resource not authorized | Pipeline permissions | Authorize only intended pipeline |
| AADSTS70021/700213 | Federation claims mismatch | Compare actual issuer/subject/audience |
| AuthorizationFailed | Management RBAC scope | Inspect principal and effective roles |
| Blob 403 | Network, auth mechanism or data RBAC | Check error code and each control separately |
| KeyBasedAuthenticationNotPermitted | Shared Key disabled | Use Entra authentication; do not enable keys |
| State lease failure | Data permissions or active lock | Identify lock owner; never force unlock active run |
| Missing subscription_id / alert_email | Runtime inputs not passed | Check variable group, env mapping, script paths |
| Undeclared variable warning | Shared tfvars contains unused fields | Review layer inputs; avoid blind deletion |
| Artifact not found | Wrong run/name/path | Check publication and current-run download |
| Approval not triggered | Stage not consuming protected resource | Inspect deployment job and checks |
| Stale plan | State changed | New plan, review and approval |
| DNS/timeout | Network or private DNS | Diagnose from intended agent network |

### State recovery drill (pending)

Use disposable state for practice. Stop writers, preserve current version, identify known-good version, obtain approval, restore using supported blob version recovery, validate state lineage/serial and actual resources, then generate and review a fresh plan. Restoring state does not restore infrastructure. No production state recovery was performed.

## 14. Independent second pass

- [ ] Explain R4 vs R5 without notes.
- [ ] Recreate the pipeline in an isolated lab or reproduce the existing simulation safely.
- [ ] Explain each ARM variable and the three identity identifiers.
- [ ] Trace Plan artifact across ephemeral agents.
- [ ] Demonstrate approved and rejected simulation paths.
- [ ] Diagnose missing variable, unauthorized resource and federation mismatch using logs or hypothetical examples.
- [ ] Explain why valid key is rejected when Shared Key is disabled.
- [ ] Explain network reachability versus identity authorization.
- [ ] Complete pending controls before actual Apply.
- [ ] Answer interview questions aloud in English.

## 15. Technical interview — English

**How do you authenticate Terraform without persistent secrets?** I use workload identity federation to exchange a trusted OIDC assertion for a short-lived Azure access token.

**Why separate Plan and Apply?** I separate execution boundaries and identities so that infrastructure changes require independent approval and least-privilege authorization.

**Can an authorized pipeline bypass an environment approval?** If the deployment path does not consume the protected environment, its checks may not run. I protect the Apply service connection and enforce the deployment path as well.

**Does Contributor grant access to blob data?** Not by itself. Azure management-plane and data-plane permissions are separate.

**Can a valid storage key override disabled Shared Key authentication?** No. Credential validity does not override authentication policy.

**How do you protect Terraform state?** I restrict backend permissions, enforce locking, use versioning and soft delete, protect network access and rehearse recovery in an isolated environment.

**How do you handle stale plans?** I generate a new plan, review the changes and obtain approval again.

**How do you troubleshoot a private backend?** I verify DNS resolution, routing, endpoint connectivity, firewall rules, authentication and data-plane authorization from the actual agent.

Practice speaking for 60 seconds: describe the flow from GitHub commit to reviewed Terraform deployment. Use whereas, even if, therefore, and in addition.

## 16. Azure / AWS analogies

| Azure | AWS approximate counterpart |
|---|---|
| Entra federated credential | IAM OIDC provider and role trust policy |
| Azure RBAC | IAM permissions policies and resource policies |
| Azure Blob backend | S3 backend |
| Blob lease | S3 lockfile when configured; different mechanism |
| Private Endpoint | VPC endpoint / PrivateLink, depending on service |
| Azure DevOps Environment checks | Deployment approval controls in CI/CD tooling |

These are conceptual mappings, not interchangeable configurations.

## 17. Completion tracker

- [x] Deployment Governance
- [x] Environment Security inspection
- [x] Service Connection Security inspection
- [x] Federation Trust visual validation
- [x] Backend RBAC inspection
- [x] State Recovery Configuration inspection
- [x] Storage Authentication Security inspection
- [ ] Network Security
- [ ] Artifact Security
- [ ] Controlled Terraform Apply
- [ ] End-to-End Validation

**Resume:** R5.5.4.11.3 — Networking screenshot. Keep R6–R8 as planned follow-on work. No infrastructure changes are required to read or review this handbook.

## 18. Reference documentation

- https://learn.microsoft.com/azure/devops/pipelines/process/approvals
- https://learn.microsoft.com/azure/devops/pipelines/library/connect-to-azure
- https://developer.hashicorp.com/terraform/language/backend/azurerm
- https://developer.hashicorp.com/terraform/cli/commands/plan
- https://learn.microsoft.com/azure/storage/common/shared-key-authorization-prevent
- https://learn.microsoft.com/azure/storage/common/storage-network-security

External references are suggested reading; not independently checked during this documentation update.
