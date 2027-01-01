# Optional reference — application instrumentation and automatic injection

**December 27, 2026. Optional, professional reading only; no schedule or completion changes.** This is a conceptual, unexecuted example based on the fictional Customer Portal Node.js API, not a claim about any client's environment.

## The telemetry path
Instrumentation generates telemetry inside a supported application/runtime. A tracer represents a request as a **trace** composed of **spans** (HTTP call, query, etc.); metrics represent aggregate measurements; logs record events. Context propagation connects calls, and log correlation can attach trace/span IDs. An Agent/Collector receives, processes and exports signals; the backend stores, queries and displays them. A dashboard or infrastructure Agent alone does not automatically create application spans.

```mermaid
flowchart LR
  P[Pod template] --> W[Admission webhook selects workload]
  W --> I[Effective pod: injector and tracer settings]
  I --> A[Application runtime emits spans]
  A --> C[Configured Agent / OTel Collector]
  C --> O[APM backend]
```

Three approaches: manual SDK calls/custom spans; automatic instrumentation via runtime bootstrap/wrapper; automatic library injection during workload creation/startup. Auto-instrumentation covers supported runtimes/frameworks and does not guarantee custom business spans. No source code change is often required for backend injection, but runtime configuration and workload recreation may be.

### AKS, Datadog and OpenTelemetry
Datadog Single Step Instrumentation (SSI) on Kubernetes may use a mutating admission webhook to select new pods by configured labels/namespaces and deliver the injector/SDK via init container or CSI, with runtime variables/volumes. The tracer loads before supported application code runs. Spans go to the configured Datadog Agent/APM endpoint and onward to the backend. OpenTelemetry Operator uses Instrumentation resources and workload annotations to inject libraries; export via OTLP to a compatible Collector or destination when configured. Choose the path according to runtime and organizational standards; avoid duplicate instrumentation.
Build on R7 request routing and R8 GitOps version traceability, plus [observability lab](labs/11-azure-observability.md) and [Datadog lab](labs/12-datadog.md). No change to IaC, Helm or the existing GitOps model is implied.

## Flutter versus backend
Flutter mobile/web runs on the client, not in a backend Pod. Datadog's Flutter SDK/plugin is generally included as a dependency and initialized in the app (directly or by an approved build/initialization wrapper), collecting RUM, errors and optionally logs. Kubernetes backend injection does not instrument the mobile app. Confirm whether “injection” refers to build-time SDK setup, runtime injection, backend APM or mobile RUM. Correlate supported client requests to backend traces only for approved hosts, with consent, redaction, safe sampling and no backend API key embedded in the client.

## Future evidence-first troubleshooting (read-only before changes)
1. Confirm the intended environment and target workload; compare desired config with effective Pod/task.
2. Verify injector selection, init container or mounted SDK, and runtime support. Do not collect secrets or full environment values.
3. Confirm tracer initialized and target receiver is reachable. Agent installed does not mean tracer loaded.
4. Generate a controlled request only in an authorized lab; verify specific trace/spans, endpoint, service/env/version, timestamps, sampling and log correlation. Healthy HTTP alone does not prove telemetry delivery.
5. If no spans arrive, isolate injection, startup, traffic, receiver/export, filters and sampling; check dropped/rejected data. If rollout/restart or collection changes are necessary, assess resource/cost, privacy and rollback and obtain explicit approval. No production changes, cloud deployment, secrets or accounts are authorized here.

In AKS/EKS, read-only examples for a confirmed lab context: `kubectl config current-context`, `kubectl get pods -n <namespace>`, `kubectl get pod <pod> -n <namespace> -o jsonpath='{.spec.initContainers[*].name}'`, and `kubectl get mutatingwebhookconfigurations` if authorized. Do not dump full pod manifests/env values. 

**Interview prompt:** “Our infrastructure monitoring is healthy but application traces are missing. How would you diagnose it?” First verify effective instrumentation and initialization, then traffic, receiver/export and the backend's filters, then correlate a controlled request. Explain RUM versus APM.

## Official references
- [Datadog injector behavior](https://docs.datadoghq.com/tracing/guide/injectors/)
- [OpenTelemetry Operator](https://opentelemetry.io/docs/platforms/kubernetes/operator/)
- [Flutter SDK](https://docs.datadoghq.com/real_user_monitoring/setup/install/)
- [OpenTelemetry docs](https://opentelemetry.io/docs/)
