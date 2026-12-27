# Optional advanced platform engineering — 2027

**Decision: December 27, 2026. Status: optional reading/backlog, not started.** Edilson's priority remains the three passes over Azure R1–R8 (understand, guided execution with evidence, independent reconstruction and English explanation). Do not change the portal sprint, schedule, validation, or progress. Read these topics only during spare time if desired. R9–R11 are future labels, not scheduled sessions, deadlines, certification requirements, or completion criteria. Activate only after the core review and explicit learner agreement. Reuse the existing fictional Monteiro Financial Services Customer Portal; no parallel lab, resources, or deployment.

| Future module | Study topics | Suggested evidence, when activated |
|---|---|---|
| R9 — Secure Delivery | SBOM, SLSA provenance, Sigstore/Cosign signatures, immutable image digests, policy-as-code (Kyverno or Gatekeeper), CI gates | Inventory and provenance tied to a digest, signature verified, same digest promoted, invalid image rejected in an approved sandbox |
| R10 — Reliability and Progressive Delivery | OpenTelemetry, Datadog APM/RUM, SLI/SLO/error budgets, Argo Rollouts canary/blue-green, incident response, DORA measures, FinOps/OpenCost | One correlated API trace; SLO window and threshold; simulated release halted on errors/latency; cost review |
| R11 — Intelligent Developer Platform | Backstage catalog/templates, golden paths, self-service and versioned Terraform modules, AI agents/MCP with scoped access, review and audit | One service template generates an auditable PR including delivery and telemetry, no autonomous production mutation |
| Later exploration | Crossplane, Gateway API, KEDA when justified | ADR compares the new abstraction with existing tooling, avoids unnecessary complexity |

## Apply it to the existing platform
- **Secure delivery:** R4/R5 quality gates, R6 Docker/ACR, R7 AKS/R8 Argo CD. Record digest instead of relying on mutable tags; generate SBOM and provenance, sign and validate according to trust policy. A signature is not a vulnerability scan.
- **Reliability:** extend existing layers 60/70 and [labs 11](labs/11-azure-observability.md)/[12](labs/12-datadog.md) with instrumentation, trace correlation, SLO and progressive delivery. Do not confuse Argo CD Synced with user-facing health.
- **Self-service:** standard Terraform modules and workload identity federation, GitHub Actions/ADO pipelines, ACR, Helm and Argo CD. Backstage provides a developer-facing interface; it is not the entire platform. AI agents/MCP propose reviewed changes only.
- **FinOps:** Azure Cost Management/Budgets, AKS requests/limits, optional OpenCost, retention and cardinality. Budget alerts are not hard spend limits.

## Read on demand
Start with [Application instrumentation and automatic injection](optional-application-instrumentation.md), relevant to the learner's current work. Then review [SLSA](https://slsa.dev/spec/v1.2/provenance), [Cosign](https://docs.sigstore.dev/cosign/signing/signing_with_containers/), [OpenTelemetry](https://opentelemetry.io/docs/), [Argo Rollouts](https://argo-rollouts.readthedocs.io/), [Backstage templates](https://backstage.io/docs/features/software-templates/), and [DORA platform engineering](https://dora.dev/capabilities/platform-engineering/).

No exercise, cost-bearing action, deploy, runtime mutation, or security-policy enforcement is authorized by this page. Assess each future exercise using observation → hypothesis → test → evidence, followed by a short English explanation. Do not treat reading, code or a diagram as evidence of successful execution.
