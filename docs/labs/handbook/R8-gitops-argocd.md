# R8 — Guia integrado de revisão visual e prática

> Fonte técnica: [guia original](https://github.com/edymonte/az400-reforcos/blob/main/relatorios/guia-sprint/R8-gitops-argocd.md), blob 38e9b823593d0d8134e37a6d8653de40ab1adbed. Material histórico preservado abaixo; outputs, assinatura, storage e agenda antigos não são evidência atual. Planejado: não presumir execução pessoal ou recursos ativos.

## Mapa mental

![R8 mapa mental](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R8-mapa-mental.svg)

## Fluxo de decisões

![R8 fluxo de decisões](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R8-fluxo-decisoes.svg)

## Sequência de prática

```mermaid
flowchart TD
 S0["Git desired state"]
 S1["Argo CD sync"]
 S2["Health e smoke tests"]
 S3["Revert e reconciliação"]
 S0 --> S1
 S1 --> S2
 S2 --> S3
```

[Guia visual completo, com arquitetura e analogias](https://github.com/edymonte/az400-reforcos/blob/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/R8-gitops-argocd-recuperacao.md)

## Antes de executar — atualização de segurança

Confirme tenant, subscription e recursos atuais com comandos de leitura. Não reutilize IDs ou nomes de storage históricos sem verificar. Não execute apply, destroy, force-unlock, alterações de rede/RBAC/OIDC ou deploy pago sem aprovação explícita. Plan pode adquirir lease e alterar metadados do backend; status pode inicializar state vazio. Não exponha state, tokens ou planos. Diagramas são ilustrações, não screenshots de execução. 

## Roteiro técnico original (histórico)

# R8 — GitOps e Argo CD: entrega da API, promoção e recuperação em produção

> **Guia visual complementar:** [abrir R8 — mapa mental, decisões e história](../guia-visual/R8-gitops-argocd-recuperacao.md). Leia antes de iniciar o roteiro técnico.

> **English immersion — start with the story:** [Read R8 illustrated story (English)](../guia-visual/historias/R8-historia-e2e-en.md). Technical steps below remain in Portuguese.

![R8 illustrated E2E story in English](../guia-visual/assets/historias/R8-historia-e2e-en.jpg)

**Tempo:** cerca de 120 minutos · **Agenda do portal:** 21/11 · **Onde:** PowerShell e editor de texto, no repositório `C:\Projects\azure-enterprise-platform` · **Risco:** nenhum. Leitura de workflows e manifests, `helm template` **local** e um YAML escrito por você num arquivo **ignorado pelo Git** (`portal\.data\drills\`). **Nenhum merge, workflow, sync ou injeção de falha.**

> **Legenda de evidência (leia antes):**
> - **[Executado em 10/11/2026]**: eu li o arquivo em `origin/main` (commit `2f0d0a0`) ou rodei o comando **localmente** e vi a saída. Nada foi executado no Azure, no GitHub Actions ou num cluster.
> - **[Do arquivo]**: está escrito no código, mas não foi executado.
> - **[Cenário hipotético]**: incidente didático. Não aconteceu.

---

## 1. Resumo em 30 segundos

No R6 você contou o fluxo do branch à produção. Aqui você **abre cada peça** desse fluxo para a aplicação: o `app.yml` que constrói e abre o PR de deploy, as duas `Application` do Argo CD, os `values.yaml` de dev e prod, o **smoke test PostSync** dentro do cluster e o `smoke.yml` de fora. Depois escreve o workflow **do zero** e um **runbook de P1**: release `Synced`, Pods da API em `CrashLoopBackOff`.

A ideia central: **CI produz uma imagem; o Git declara o estado desejado; o Argo CD reconcilia; os testes de API provam a experiência.** `Synced` não é `Healthy`, e `Healthy` não é "a API de negócio funciona".

Pergunta de entrevista: *"Your GitOps release is Synced, but customers get errors from the API. How would you prove which endpoint failed, restore service through Argo CD and prevent recurrence?"*

---

## 2. Antes de começar

| Item | Valor |
|---|---|
| Repositório | `C:\Projects\azure-enterprise-platform` (atualize: `git switch main; git pull --ff-only`, veja o R7) |
| Pipeline da aplicação | `.github/workflows/app.yml` |
| Smoke externo | `.github/workflows/smoke.yml` |
| Argo CD | `gitops/apps/portal-dev.yaml`, `gitops/apps/portal-prod.yaml` |
| Estado desejado | `gitops/envs/{dev,prod}/values.yaml` e `platform.values.yaml` |
| Smoke interno | `gitops/charts/customer-portal/templates/smoke-test.yaml` |
| Fluxo oficial | `docs/E2E-FEATURE-FLOW.md`, `docs/decisions/ADR-0003-ci-opens-prs-never-deploys.md` |
| Pré-requisito | **R7** (você precisa saber o que `/readyz`, `/api/info` e `/api/products` fazem) |

---

## 3. Conceitos que você precisa entender

### 3.1 Três commits diferentes — não confunda

| O quê | Onde | Exemplo |
|---|---|---|
| **Commit de código** | `main`, em `app/**` | O SHA vira a **tag da imagem** (`TAG: ${{ github.sha }}`) |
| **Imagem** | ACR | `<acr>.azurecr.io/customer-portal-api:<sha>` |
| **Commit de deploy** | `main`, em `gitops/envs/dev/values.yaml` | PR `deploy(dev): customer-portal <sha>` |

Em incidente, a primeira coisa a anotar é **os três**. O rollback é sobre o **terceiro**.

### 3.2 O que cada Application do Argo CD declara [Do arquivo]

| Campo | `portal-dev` | `portal-prod` |
|---|---|---|
| `repoURL` / `targetRevision` | este repositório, **`main`** | este repositório, **`main`** |
| `path` | `gitops/charts/customer-portal` | o mesmo chart |
| `valueFiles` | `envs/dev/platform.values.yaml` + `envs/dev/values.yaml` | `envs/prod/…` |
| `destination` | `https://kubernetes.default.svc`, namespace `portal-dev` | mesmo cluster, `portal-prod` |
| `syncPolicy.automated` | `prune: true`, `selfHeal: true` | **igual** |
| `syncOptions` | `CreateNamespace=true` | igual |

Consequências:
- **Dev e prod são o mesmo chart com valores diferentes, no mesmo cluster.** Promover é mudar um arquivo de valores, por PR.
- **`selfHeal: true`**: qualquer `kubectl edit`/`scale`/`rollout undo` num recurso gerenciado é **desfeito** na próxima reconciliação.
- **`prune: true`**: apagar um template do chart **apaga** o recurso no cluster.
- **Prod também está em auto-sync.** O único portão humano para produção é o **merge do PR de promoção**.

### 3.3 Synced × Healthy × API funcionando

| Estado | O que significa | O que **não** prova |
|---|---|---|
| **Synced** | O que está no cluster bate com o que o Git renderiza | Que os Pods subiram |
| **Healthy** | O Argo CD avaliou os recursos (Deployment com réplicas disponíveis, etc.) | Que `/api/products` responde |
| **PostSync OK** | O Job `customer-portal-smoke` passou | Que o caminho **público** (DNS, Front Door, Ingress) funciona |
| **`smoke.yml` OK** | A URL pública serve a versão esperada e devolve produtos | Todos os fluxos de negócio |

### 3.4 Os dois smoke tests [Do arquivo]

**Interno — PostSync** (`smoke-test.yaml`), roda **depois de cada sync**:
1. Até 30 tentativas (10 s cada) de `GET http://customer-portal-api/api/info` até `version` == `EXPECTED_VERSION` (a tag do `values.yaml`);
2. `GET /api/products` (caminho do banco);
3. `GET http://customer-portal-web/`.
Se falhar, o **sync é marcado como Failed**. `backoffLimit: 0`, prazo de 420 s. A NetworkPolicy libera a porta 8080 para Pods com `component: smoke-test`.

**Externo — `smoke.yml`**, roda em push na `main` que mude `gitops/envs/**`:
- Descobre qual ambiente mudou (`git diff HEAD^ HEAD`);
- Se a variável `PORTAL_DEV_URL`/`PORTAL_PROD_URL` **não existir**, **pula** com um aviso (camada edge não implantada);
- Faz polling de `$URL/api/info` por até 15 min, compara a versão e conta os produtos de `/api/products`.

### 3.5 Tag do SHA × digest

O workflow marca a imagem com o **SHA do commit** e a promoção **copia a tag** de dev para prod. Isso é rastreável, mas uma tag **pode ser sobrescrita** se o registry permitir. O **digest** (`@sha256:…`) fixa os bytes. Digest **não está implementado** aqui; é uma melhoria que você pode propor, não afirmar.

---

## 4. Passo a passo

Os IDs dos passos são os mesmos do portal.

### Passo 1 — `map-app-pipeline`: commit → testes → scan → ACR → PR GitOps → Argo CD (guiado)

```mermaid
flowchart LR
 A["Passo 1 — `map-app-pipeline`: commit → testes → scan → ACR → PR GitOps → Argo CD (guiado)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
cd C:\Projects\azure-enterprise-platform
Get-Content .github/workflows/app.yml
Get-Content gitops/apps/portal-dev.yaml
```

**Antes de ler, preveja:** qual job fala com o Kubernetes? Onde está o `kubectl`?

Preencha a tabela com as suas palavras, depois confira [Executado em 10/11/2026, leitura]:

| Elemento | No `app.yml` |
|---|---|
| Gatilho | `push` na `main` com `paths: ['app/**']`; `workflow_dispatch` com `promote_to_prod` |
| Permissões | `id-token: write`, `contents: write`, `pull-requests: write` |
| Condição do build | `!inputs.promote_to_prod && vars.AZURE_CLIENT_ID != ''` → **pula** enquanto a identidade não existir |
| Environment | `lab` (subject OIDC `environment:lab`) |
| Etapas | checkout → `npm ci && npm test` → `azure/login@v2` (OIDC) → `docker build` api e web → Trivy (falha em CRITICAL, **só da imagem da API**) → `az acr login` + push → `sed` na tag de `gitops/envs/dev/values.yaml` → `create-pull-request` |
| PR de deploy | branch `deploy/dev-<sha>`, só `gitops/envs/dev/values.yaml`, token `GITOPS_PR_TOKEN` ou `github.token` |
| Promoção | job `promote`: copia as tags de dev para prod e abre PR `promote/prod-<run_id>` |
| Quem fala com o cluster | **ninguém no pipeline**. O Argo CD puxa do Git |

**Parte de API de automação (do catálogo):** escreva em duas frases quando usaria a **REST API do GitHub/Azure DevOps** (ler runs e PRs de forma reproduzível para juntar evidência de incidente) e por que isso é diferente de uma **service connection** do Azure DevOps (identidade confiável que o pipeline usa para falar com o Azure; não é uma rota HTTP de negócio). Lembre: **401** = sem autenticação válida, **403** = sem permissão, **429** = limite de taxa (respeite `Retry-After`).

---

### Passo 2 — `render-and-reconcile`: comparar renders de DEV/PROD e as Applications (parcial)

```mermaid
flowchart LR
 A["Passo 2 — `render-and-reconcile`: comparar renders de DEV/PROD e as Applications (parcial)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
helm template portal-dev gitops/charts/customer-portal -n portal-dev `
  -f gitops/envs/dev/platform.values.yaml -f gitops/envs/dev/values.yaml > $env:TEMP\portal-dev.yaml
helm template portal-prod gitops/charts/customer-portal -n portal-prod `
  -f gitops/envs/prod/platform.values.yaml -f gitops/envs/prod/values.yaml > $env:TEMP\portal-prod.yaml
Compare-Object (Get-Content $env:TEMP\portal-dev.yaml) (Get-Content $env:TEMP\portal-prod.yaml)
Compare-Object (Get-Content gitops/apps/portal-dev.yaml) (Get-Content gitops/apps/portal-prod.yaml)
```

**Preveja:** quais linhas vão diferir entre dev e prod? A imagem vai ser igual?

**O que obtive** [Executado em 10/11/2026, helm v4.2.2, sem cluster]: os dois renders têm **os mesmos 11 objetos** (incluindo o Job PostSync). Todas as diferenças:

| Campo | dev | prod |
|---|---|---|
| `host` do Ingress | `portal-dev.edymonte.com.br` | `portal.edymonte.com.br` |
| HPA | 1–3 | 2–6 |
| label `mfs.io/environment` e `APP_ENV` | `dev` | `prod` |
| imagem da API | `customer-portal-api:bootstrap` | `customer-portal-api:bootstrap` |

As duas imagens são iguais **por acaso**: ambas ainda estão na tag inicial e sem registry (veja o R7, passo 2). Nas Applications, só mudam `name`, `valueFiles` e `namespace`.

**Pergunta de fixação:** você roda `kubectl -n portal-prod scale deploy/customer-portal-web --replicas=5`. O que acontece? *(Resposta: o `selfHeal` volta para o valor do Git na próxima reconciliação.)*

---

### Passo 3 — `api-smoke`: contrato do smoke test de API (parcial)

```mermaid
flowchart LR
 A["Passo 3 — `api-smoke`: contrato do smoke test de API (parcial)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
Get-Content gitops/charts/customer-portal/templates/smoke-test.yaml
Get-Content .github/workflows/smoke.yml
```

Escreva o **seu contrato** numa tabela: método, URL, status esperado, campo verificado no corpo, e o que a falha significa.

<details><summary>Referência</summary>

| Chamada | Esperado | Verifica | Se falhar |
|---|---|---|---|
| `GET /healthz` | 200 | processo vivo | Pod quebrado (liveness reinicia) |
| `GET /readyz` | 200 | banco alcançável | Pod fora do Service; 503 no Ingress |
| `GET /api/info` | 200, `version` == tag | **versão certa no ar** | Rollout não terminou ou imagem errada |
| `GET /api/products` | 200, lista não vazia | **caminho de negócio** | 500 = banco/chaos; 503 = sem Pod pronto |

- Smoke usa só **GET** (idempotente, seguro de repetir). `POST/PUT/PATCH/DELETE` mudam estado: não entram em smoke de produção sem dados de teste.
- **Retentativas** só para GET e erros transitórios (5xx, timeout, 429 com `Retry-After`), com limite. 401/403/404 **não** melhoram com retry.
- Se a API exigisse token: *bearer* em secret, nunca no log; um 401 no smoke indica credencial do teste, não a API.
- **Fronteiras:** o PostSync testa **dentro** do cluster (`http://customer-portal-api`); o `smoke.yml` testa **de fora** (DNS + Front Door + Ingress). Um pode passar e o outro falhar.
- `/healthz` 200 com `/api/products` 500: o processo está vivo, o banco não. Pod "saudável" com API de negócio quebrada.

</details>

---

### Passo 4 — `write-cd-yaml`: escrever o workflow do zero (solo)

```mermaid
flowchart LR
 A["Passo 4 — `write-cd-yaml`: escrever o workflow do zero (solo)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
cd C:\Projects\aep-portal
New-Item -ItemType Directory -Force portal\.data\drills | Out-Null
if (-not (Test-Path portal\.data\drills\r8-app-gitops.yml)) { New-Item -ItemType File portal\.data\drills\r8-app-gitops.yml }
code portal\.data\drills\r8-app-gitops.yml
```

> O portal sugere `New-Item -Force` no arquivo. **Não use `-Force` num arquivo**: ele zera o conteúdo se você já tiver começado. O comando acima só cria se não existir.

**Escreva de memória**, sem abrir o `app.yml`. Precisa ter:
1. gatilho `push` na `main` filtrado por `app/**` e `workflow_dispatch` com entrada de promoção;
2. permissões mínimas (`id-token: write`, `contents`, `pull-requests`);
3. job de build: checkout, testes, `azure/login` com variáveis do repositório, build, scan, push ao ACR;
4. PR de deploy em `gitops/envs/dev/values.yaml`;
5. job de promoção separado que **copia** a tag de dev para prod (sem rebuild) e abre outro PR;
6. **nenhum** `kubectl` nem kubeconfig.

**Salve a sua tentativa no portal antes de consultar.** Depois peça a revisão ao agente `revisor-yaml`, que devolve achados e uma escada de pistas, não a resposta pronta. **Não rode** o workflow.

---

### Passo 5 — `p1-recovery`: Synced, Pods da API em CrashLoopBackOff (solo)

```mermaid
flowchart LR
 A["Passo 5 — `p1-recovery`: Synced, Pods da API em CrashLoopBackOff (solo)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


[Cenário hipotético] 14:02 — PR de promoção `deploy(prod)` mergeado com a tag `a1b2c3d`. 14:05 — Argo CD `portal-prod`: **Synced**, **Degraded**; sync operation **Failed** (PostSync). 14:06 — alertas de 503 no `portal.edymonte.com.br`. Os Pods novos da API estão em `CrashLoopBackOff`.

Escreva o runbook com estas seções, uma a três frases cada: **Observação → Hipótese → Teste somente leitura → Evidência → Contenção → Revert no Git → Verificação → Prevenção**. Inclua a **linha do tempo**, o **ponto de aprovação** e uma **atualização em inglês para o cliente** (três frases).

Comandos de leitura (só com cluster autorizado; hoje **não** rode):

```powershell
kubectl -n portal-prod get deployment,pods,svc,endpointslices
kubectl -n portal-prod describe pod <pod-name>
kubectl -n portal-prod logs <pod-name> --previous
kubectl -n argocd get application portal-prod -o jsonpath="{.status.sync.status} {.status.health.status} {.status.sync.revision}"
```

**Pistas:**
- Alguém sugere `kubectl rollout undo`. Com `selfHeal: true`, quanto tempo isso dura?
- O rollback durável é um commit. Qual arquivo ele muda, e qual tag volta?

<details><summary>Referência — abrir só depois de escrever</summary>

1. **Contenção:** congelar promoções e merges em `gitops/envs/prod/`. Avisar o canal do incidente.
2. **Evidência:** tag `a1b2c3d`, run do `app.yml`, PR de promoção; Argo CD (`sync.revision`, Synced/Degraded, log do Job PostSync); `describe pod` (Last State, Exit Code), `logs --previous`, EndpointSlices (pode haver Pods antigos ainda prontos, se o rollout parou).
3. **Decisão:** a release é a causa (correlação com o horário e com os Pods novos). Verificar se a release trouxe **migração de banco**: revert de imagem não desfaz dados.
4. **Aprovação:** PR `git revert <commit de promoção>`, que devolve a tag anterior em `gitops/envs/prod/values.yaml`. Revisão de prod e merge.
5. **Recuperação:** o Argo CD reconcilia sozinho (auto-sync). **Não** usar `rollout undo` como solução final. Ele reativa o **ReplicaSet** anterior (R7, seção 3.1), mas o Git ainda declara a imagem ruim e o `selfHeal` reaplica o template novo.
6. **Verificação:** Synced + Healthy, PostSync OK, réplicas prontas, `GET /api/info` com a versão anterior, `GET /api/products` 200 e `smoke.yml` verde.
7. **Prevenção:** o que deixou passar? Por exemplo, a release foi promovida sem tempo suficiente em dev, ou o teste não cobria o erro de inicialização. Registrar o tempo até restaurar e a causa raiz.

**Atualização ao cliente (exemplo):** *"We identified that the 14:02 release caused errors in the product API. We rolled back to the previous version at 14:20 and the service is responding normally. We are investigating the root cause and will share a report."*

</details>

---

## 5. Perguntas de recall (estude as respostas)

1. **Por que o `app.yml` abre um PR de GitOps em vez de rodar `kubectl apply`? E se alguém editar o Deployment à mão?**
   O CI testa, constrói, escaneia e publica a imagem, depois **propõe** a mudança no Git. O Argo CD puxa e reconcilia, então o CI não precisa de kubeconfig. Com `selfHeal`, a edição manual é desfeita.
2. **Como provar que prod roda a mesma imagem testada em dev? Por que digest é mais forte que tag?**
   Comparar a tag em `envs/dev` e `envs/prod` e o `imageID` dos Pods em execução. A promoção copia a tag, sem rebuild. O digest fixa os bytes mesmo que uma tag seja movida.
3. **O Argo CD pode estar Synced/Healthy com `GET /api/products` falhando?**
   Sim. Synced é paridade com o Git; Healthy é saúde dos recursos. `/api/info` confirma a versão; `/api/products` exercita o banco. O smoke precisa das duas.
4. **Por que `kubectl rollout undo` não é o rollback durável com auto-sync?**
   O Git ainda declara a imagem ruim e o `selfHeal` pode reaplicá-la. Reverter o commit de deploy no Git, aprovar, deixar o Argo CD reconciliar e verificar readiness e a rota de negócio.
5. **Quando usar a REST API do GitHub/Azure DevOps em vez da UI? Service endpoint × endpoint HTTP? 401, 403, 429?**
   Para inspeção reproduzível e somente leitura de runs/PRs e integrações, com token de escopo mínimo, paginação e limite de taxa. Service connection é a identidade que o pipeline usa para um serviço externo, não uma rota. 401 autenticação, 403 permissão, 429 limite (`Retry-After`, backoff).

---

## 6. Critérios de conclusão (o portal confere)

| Critério | Como se prova |
|---|---|
| `recall-recorded` | 5 respostas antes das soluções |
| `attempts-recorded` | uma tentativa por passo obrigatório |
| `gitops-flow-reviewed` | mapa pipeline → GitOps + resultados estáticos do Helm. **Não apresentar como deploy** |
| `api-incident-reviewed` | raciocínio de método/status/retry, contrato do smoke, **seu YAML** e o runbook P1. Argo CD/AKS ao vivo ficam para as sessões da plataforma |
| `english-answer` | 60–90 s em inglês |
| `feedback-recorded` | notas, lacunas e próximo passo |

---

## 7. Explique em inglês

**Pergunta:** *"Your GitOps release is Synced, but customers get errors from the API. How would you prove which endpoint failed, restore service through Argo CD and prevent recurrence?"*

**Resposta modelo:**
> "I first correlate three things: the code commit, the image tag and the GitOps deploy commit. Then I compare the desired state in Git with the Argo CD Application and the Deployment, and I look at Pod events, readiness and the previous logs. Synced only means the cluster matches Git; it does not mean the products endpoint works, so I check /api/info for the version and /api/products for the business path. If the release is the cause, I revert the deploy commit in Git to the last known good image, get it reviewed, and let Argo CD reconcile. A kubectl rollout undo would be undone by self-heal. Then I confirm ready Pods, the version, a 200 from /api/products and the external smoke test, and I document the root cause and the missing gate."

**Acompanhamento:** *Why does CI change Git instead of deploying directly to AKS?* · *How can Argo CD be Synced while the business endpoint fails?* · *How do you prove prod runs the exact image tested in dev?* · *How would you diagnose an API call that gets 401, 403 or 429?*

**Vocabulário:** *desired state* · *reconciliation* · *self-heal* · *drift* · *PostSync hook* · *known-good image* · *time to restore*.

---

## 8. Pegadinhas (o que a leitura dos arquivos revelou)

| Ponto | O que o código mostra | Como falar em entrevista |
|---|---|---|
| Prod em auto-sync | `portal-prod` tem `automated` com `prune` e `selfHeal`, igual a dev | "The human gate for production is the promotion PR merge" |
| Promoção copia o arquivo de dev | O job `promote` lê a tag **de `envs/dev/values.yaml` no Git**, não a que está rodando em dev | "I check dev is healthy on that tag before I merge the promotion" |
| Promoção sem environment | O job `promote` não declara `environment`; o portão é a revisão do PR | "Approval is on the pull request, not on the job" |
| Scan só da API | O Trivy escaneia a imagem da **API**; a do **web** é enviada sem scan | "I would add the web image to the scan" |
| Build pulado | `vars.AZURE_CLIENT_ID` vazio → o job `build` não roda | "The pipeline is gated on the identity existing" |
| `GITHUB_TOKEN` não dispara workflows | Por isso o `GITOPS_PR_TOKEN` (PAT). É o único segredo do fluxo (R6) | "No secret for Azure; a scoped token for the PR" |
| Smoke externo pula | Sem `PORTAL_*_URL`, o `smoke.yml` passa com aviso | "A skipped check is not a passed check" |
| Tag, não digest | `TAG: ${{ github.sha }}` | "Digest pinning is the next hardening step" |
| `New-Item -Force` | Zera o arquivo de drill existente | Use o comando do passo 4 |

---

## 9. Como refazer sozinho (checklist)

- [ ] Responder o recall **sem consultar**.
- [ ] Passo 1: tabela do `app.yml` e quem fala com o cluster; REST API × service connection.
- [ ] Passo 2: renderizar dev e prod, listar diferenças, explicar `selfHeal` e `prune`.
- [ ] Passo 3: contrato do smoke (método, status, campo, significado) e as duas fronteiras.
- [ ] Passo 4: o workflow do zero, salvo antes de consultar, e revisado.
- [ ] Passo 5: runbook P1 com linha do tempo, aprovação e atualização ao cliente.
- [ ] Falar 60–90 s em inglês, sem ler, e registrar o feedback.

**Depois do R8:** a validação ao vivo de AKS e Argo CD fica para as sessões C012–C018 e C022. Nenhuma renderização offline prova deploy.
