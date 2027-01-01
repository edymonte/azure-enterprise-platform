# R6 — Guia integrado de revisão visual e prática

> Fonte técnica: [guia original](https://github.com/edymonte/az400-reforcos/blob/main/relatorios/guia-sprint/R6-integracao-github-ado.md), blob 251f3e099d7d4500a4834a45753a001ea5b127ff. Material histórico preservado abaixo; outputs, assinatura, storage e agenda antigos não são evidência atual. Planejado: não presumir execução pessoal ou recursos ativos.

## Arquitetura visual

![R6 arquitetura](assets/R6-architecture.svg)

**Como ler:** Feature branch / PR → CI quality gate → ACR → GitOps PR. As setas representam a sequência lógica de revisão, não necessariamente tráfego.

**Roteiro de inspeção:** GitHub Actions ou ADO Pipelines → runs; ACR → Repositories; GitOps → PR.

**Decisão técnica:** Construir uma vez, promover o mesmo artefato; GitOps faz CD.

O diagrama é didático; use os comandos e checkpoints abaixo para verificar o ambiente.

## Fluxo de decisões

[Mapa histórico complementar](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R6-fluxo-decisoes.svg)

O fluxo local abaixo permanece disponível sem depender da imagem externa.

## Sequência de prática

```mermaid
flowchart TD
 S0["Branch e pull request"]
 S1["Testes e quality gate"]
 S2["Docker e registry"]
 S3["Promoção e GitOps"]
 S0 --> S1
 S1 --> S2
 S2 --> S3
```

[Guia visual completo, com arquitetura e analogias](https://github.com/edymonte/az400-reforcos/blob/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/R6-entrega-e2e-gitops.md)

## Antes de executar — atualização de segurança

Confirme tenant, subscription e recursos atuais com comandos de leitura. Não reutilize IDs ou nomes de storage históricos sem verificar. Não execute apply, destroy, force-unlock, alterações de rede/RBAC/OIDC ou deploy pago sem aprovação explícita. Plan pode adquirir lease e alterar metadados do backend; status pode inicializar state vazio. Não exponha state, tokens ou planos. Diagramas são ilustrações, não screenshots de execução. 

## Roteiro técnico original (histórico)

# R6 — Recap integrado: uma mudança, do branch à produção, no GitHub Actions e no Azure DevOps

> **Guia visual complementar:** [abrir R6 — mapa mental, decisões e história](../guia-visual/R6-entrega-e2e-gitops.md). Leia antes de iniciar o roteiro técnico.

> **English immersion — start with the story:** [Read R6 illustrated story (English)](../guia-visual/historias/R6-historia-e2e-en.md). Technical steps below remain in Portuguese.

![R6 illustrated E2E story in English](../guia-visual/assets/historias/R6-historia-e2e-en.jpg)


**Tempo:** cerca de 60 minutos · **Onde:** PowerShell (leitura) e editor de texto · **Risco:** nenhum. É só **leitura e escrita**: não há chamada de nuvem, e não há checker automático neste bloco.

> **Legenda de evidência (leia antes):**
> - **[Executado em 06/11/2026]**: eu li o arquivo ou rodei o comando e vi o resultado (somente leitura do repositório).
> - **[Do arquivo]**: está escrito no código, mas não foi executado.
> - **[Cenário futuro]**: acontece de verdade nas sessões **C017** e **C022**, quando o AKS estiver de pé. Não foi executado aqui.

---

## 1. Resumo em 30 segundos

Aqui você junta os cinco blocos anteriores e **conta uma mudança de ponta a ponta**: do branch de feature até produção, dizendo, em cada etapa, **qual arquivo e qual controle** existem no GitHub Actions e no Azure DevOps. O resultado final é um relato de **dois minutos** que você consegue falar de cabeça.

Pergunta de entrevista: *"Walk me through your CI/CD: how does a change get from a developer's branch to production, in GitHub Actions and in Azure DevOps?"*

---

## 2. Antes de começar

| Item | Valor |
|---|---|
| Repositório | `C:\Projects\azure-enterprise-platform` |
| Fluxo ponta a ponta | `docs/E2E-FEATURE-FLOW.md` (seção "The standard loop") |
| Decisão de arquitetura | `docs/decisions/ADR-0003-ci-opens-prs-never-deploys.md` |
| Workflows do GitHub | `.github/workflows/` → `app.yml`, `ci.yml`, `infra.yml`, `smoke.yml` |
| Pipelines do Azure DevOps | `pipelines/azure-devops/` → `app.yml`, `infra.yml`, `templates/terraform-layer.yml` |
| Pré-requisitos | os blocos **R4** (GitHub Actions) e **R5** (Azure DevOps) |

> O incidente `AADSTS700213` nos jobs de plan **não faz parte do sprint**: ele abre a sessão **C003**.

---

## 3. Conceitos que você precisa entender

### 3.1 O laço padrão (resumo)

```
feature branch → PR com CI e checks obrigatórios → squash merge na main
  → pipeline de app: build + scan + push da imagem (uma vez) → abre um PR no GitOps (dev)
  → Argo CD sincroniza → teste de fumaça (PostSync)
  → PR de promoção para prod (mesma imagem) → sincroniza → teste de fumaça
Mudança de infra: o PR mostra o terraform plan; uma execução manual aplica depois da aprovação do environment.
```

### 3.2 Por que o CI abre um PR em vez de implantar (GitOps)

**ADR-0003** [Do arquivo]: os pipelines de app (GitHub Actions e Azure DevOps) fazem build, scan e push da imagem e **abrem um PR** que muda `gitops/envs/dev/values.yaml`. A promoção para prod é **outro PR**. Pessoas fazem o merge.
- ✅ A identidade do pipeline só precisa **empurrar para o ACR e abrir PR**: nenhuma credencial do Kubernetes.
- ✅ Todo deploy é um commit revisado e reversível; o **rollback** é um `git revert`.
- ⚠️ Um merge a mais por deploy.

Quem **aplica** no cluster é o **Argo CD**, que puxa do Git (modelo *pull*).

### 3.3 "Construir uma vez, promover a mesma imagem"

A imagem construída a partir da `main` é **o mesmo artefato** promovido a todos os ambientes. O que foi testado em dev é o que roda em prod; reconstruir por ambiente quebra essa garantia.

No código, a imagem é marcada com o **SHA do commit** [Do arquivo]: `TAG: ${{ github.sha }}` no GitHub e `tag: $(Build.SourceVersion)` no Azure DevOps. A promoção **copia as tags de dev para prod** no `gitops/envs/prod/values.yaml`. Fixar por **digest** seria um endurecimento a mais, que **não está implementado** aqui.

### 3.4 Onde uma pessoa decide

- **Pull request:** revisão e *checks* obrigatórios antes do merge.
- **Environment de infra:** *required reviewers* (GitHub) ou *Approvals and checks* (Azure DevOps) antes do `apply`.
- **Deploy:** o merge do PR de GitOps.

**Nada é aplicado à mão**, e o pipeline nunca fala com o cluster.

---

## 4. Passo a passo

### Passo 1 — Ler o laço padrão

```mermaid
flowchart LR
 A["Passo 1 — Ler o laço padrão"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
cd C:\Projects\azure-enterprise-platform
Get-Content docs/E2E-FEATURE-FLOW.md | Select-String -Context 0,20 "The standard loop"
```

Escreva as etapas **com as suas palavras, uma linha cada**. Pistas: *onde uma pessoa aprova algo?* → *qual etapa nunca acontece do seu notebook?*

**Resposta de referência** [Do arquivo]: branch → PR (CI + checks obrigatórios) → merge → `app.yml` constrói e envia uma vez → PR de deploy em `gitops/envs/dev` → Argo CD sincroniza → teste de fumaça → PR de promoção para prod (mesma imagem) → sincroniza → teste de fumaça. Pessoas aprovam PRs e o gate do environment; nada é aplicado à mão.

---

### Passo 2 — Mapear cada etapa para as duas ferramentas

```mermaid
flowchart LR
 A["Passo 2 — Mapear cada etapa para as duas ferramentas"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
Get-ChildItem .github/workflows, pipelines/azure-devops -Recurse -Filter *.yml | Select-Object FullName
```

**Arquivos que existem** [Executado em 06/11/2026]:
```
.github\workflows\app.yml    .github\workflows\ci.yml    .github\workflows\infra.yml    .github\workflows\smoke.yml
pipelines\azure-devops\app.yml    pipelines\azure-devops\infra.yml    pipelines\azure-devops\templates\terraform-layer.yml
```

Preencha, para **cada etapa**, o arquivo e o controle nas duas colunas. Depois compare com a tabela abaixo.

| Etapa | GitHub Actions | Azure DevOps |
|---|---|---|
| CI no pull request | `ci.yml` (`pull_request`): terraform por camada, app, portal, helm, trivy e guarda de segredos | **Não há pipeline de CI equivalente** em `pipelines/azure-devops/`. O `app.yml` tem `pr: none` |
| Build, scan e push | `app.yml`: job `build` no environment `lab`, `azure/login` (OIDC), Trivy, push ao ACR | `app.yml`: stages `Test` → `Build` (docker build, Trivy, push com `AzureCLI@2` e a conexão `sc-mfs-lab-wif`) |
| PR de deploy (dev) | `peter-evans/create-pull-request`, com o token `GITOPS_PR_TOKEN` ou, se faltar, `github.token` | stage `GitOps`: clona, faz push e abre o PR pela API do GitHub com o `GITOPS_GITHUB_TOKEN` |
| Promoção para prod | `app.yml` por `workflow_dispatch` com `promote_to_prod`: copia as tags de dev e abre o PR | **Não existe estágio de promoção** no `app.yml` do Azure DevOps: o arquivo termina no PR de dev |
| Teste de fumaça externo | `smoke.yml` (push em `gitops/envs/**` ou manual) | Sem equivalente |
| Plan de infra | `infra.yml`: matriz por camada, OIDC com subject `pull_request`, `-lock=false`, comentário no PR | `infra.yml`: Validate → Plan (gatilho `pr` em `infra/*`); o plan **pega o lock** e não comenta no PR |
| Apply de infra | `infra.yml` por `workflow_dispatch`: environment `lab`, `concurrency: tfstate-<camada>` | `infra.yml`: stage Apply, deployment job no environment `mfs-lab` (aprovação no environment) |
| Identidade | OIDC: credenciais federadas (subjects `pull_request`, `ref:refs/heads/main`, `environment:lab`) | Service connection com WIF `sc-mfs-lab-wif` (**ainda não existe** na organização; veja o R5) |
| Reaproveitar | reusable workflow ou composite action | template de steps, jobs ou stages |

[Do arquivo], conferido em 06/11/2026.

**A moral:** o mapa **não é 1 para 1**. Em entrevista, saber **onde os dois lados divergem** vale mais do que repetir que "são equivalentes".

---

### Passo 3 — Quando você escolheria cada ferramenta

```mermaid
flowchart LR
 A["Passo 3 — Quando você escolheria cada ferramenta"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


Escreva **três motivos** para um cliente escolher o GitHub Actions e **três** para o Azure DevOps, pensando numa equipe em que você poderia entrar.

**Pistas:** *onde o código já mora? o que a empresa já paga e governa?* → *Boards, Test Plans e permissões finas de projeto versus marketplace, experiência do desenvolvedor e GitHub Advanced Security.*

**Resposta de referência:**
- **GitHub Actions:** código já no GitHub, marketplace e reusable workflows, experiência do desenvolvedor, GitHub Advanced Security.
- **Azure DevOps:** a empresa já usa Boards, Test Plans e Artifacts, permissões finas por projeto e *checks* sobre recursos, pipelines e templates já existentes.
- Muitos clientes usam **os dois**: saiba **traduzir** um no outro.

---

### Passo 4 — Roteiro do relato de 2 minutos (passo solo)

```mermaid
flowchart LR
 A["Passo 4 — Roteiro do relato de 2 minutos (passo solo)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


Escreva **cinco tópicos** que você falará no inglês: contexto, fluxo, identidade sem segredo, aprovações e **um trade-off**. Tópicos para falar, não frases completas.

**Pistas:** *comece pelo contexto de negócio (o portal do cliente MFS), não pelas ferramentas* → *termine com um trade-off: os PRs do GitOps adicionam um passo, mas dão auditoria e rollback fácil.*

Não há gabarito: o seu roteiro é seu. A revisão confere se cobre **contexto, fluxo, OIDC/WIF, aprovações e um trade-off**.

---

## 5. Perguntas de recall (estude as respostas)

1. **Sem consultar: as etapas por que uma mudança passa, do branch à produção.**
   Branch → PR com CI e checks obrigatórios → squash merge → pipeline de app constrói e envia a imagem uma vez e abre um PR de GitOps para dev → Argo CD sincroniza → teste de fumaça → PR de promoção para prod com a mesma imagem → sincroniza → teste de fumaça. Infra: o PR mostra o plan e uma execução manual aplica depois da aprovação do environment.
2. **Por que o CI abre um PR em vez de implantar no cluster?**
   GitOps (ADR-0003): o Git é a fonte da verdade e o Argo CD puxa e aplica. Todo deploy é um commit revisado, o desvio é corrigido e o rollback é um `git revert`. Os pipelines nunca recebem credenciais do cluster.
3. **O que significa "construir uma vez, promover a mesma imagem" e por que importa?**
   A imagem construída a partir da `main` é o mesmo artefato promovido a todos os ambientes. O que foi testado em dev é o que roda em prod. Reconstruir por ambiente quebra essa garantia.

---

## 6. Critérios de conclusão (o portal confere)

| Critério | Como se prova |
|---|---|
| `recall-recorded` | 3 respostas antes das soluções |
| `attempts-recorded` | uma tentativa por passo |
| `flow-explained` | o fluxo e o mapa GitHub ↔ Azure DevOps **revisados**: cada etapa com o seu arquivo e o seu controle nas duas ferramentas |
| `english-answer` | 60–90 s em inglês |
| `feedback-recorded` | notas, lacunas e próximo passo |

Este bloco **não tem checker automático**: a prova é a revisão do seu mapa e do seu relato.

---

## 7. Explique em inglês

**Pergunta:** *"Walk me through your CI/CD: how does a change get from a developer's branch to production, in GitHub Actions and in Azure DevOps?"*

**Resposta modelo:**
> "A developer opens a pull request; CI runs lint, tests, the build and a scan, and the checks are required before the squash merge. On main the pipeline builds the image once, pushes it to ACR and opens a pull request to the GitOps folder for dev. Argo CD syncs it and a smoke test runs after the sync. Promotion to production is another pull request with the same image. The pipelines never touch the cluster, and cloud access has no stored secret: GitHub uses OIDC federated credentials and Azure DevOps a workload identity federation service connection, and applies wait for an environment approval. Rollback is a git revert. The same flow exists in both tools, so I can work with either team."

> **Ajuste de precisão (veja a seção 8):** "no stored secret" vale para o **acesso à nuvem**. O PR de GitOps usa um **token (PAT)**, obrigatório no Azure DevOps. Se perguntarem, diga isso de forma direta.

**Acompanhamento:** *Why does the pipeline not deploy to the cluster?* · *How do you roll back?*

**Vocabulário:** *GitOps* · *to promote an image* · *required checks* · *squash merge* · *smoke test* · *rollback* · *trade-off*.

---

## 8. Pegadinhas (o que a leitura dos arquivos revelou) [Do arquivo]

| Ponto | O que o código mostra | Como falar em entrevista |
|---|---|---|
| "Sem segredo" | O acesso à **nuvem** não usa segredo. Mas o PR de GitOps usa um **PAT**: `GITOPS_GITHUB_TOKEN` no Azure DevOps (variable group ligado ao Key Vault) e `GITOPS_PR_TOKEN` no GitHub (com `github.token` como alternativa) | "Sem segredo para o Azure. Para abrir o PR uso um token de escopo mínimo, guardado no Key Vault ou nos secrets" |
| PR aberto pelo próprio pipeline | O comentário no `app.yml` explica: PRs abertos com `GITHUB_TOKEN` **não disparam workflows**, então os checks obrigatórios nunca reportariam; um PAT resolve | "Escolhi um token com escopo mínimo para que os checks obrigatórios rodem no PR de deploy" |
| Azure DevOps sem CI de PR | Só `app.yml` e `infra.yml`; o `app.yml` tem `pr: none` | "O CI obrigatório fica no GitHub; o Azure DevOps aqui cobre build e infra" |
| Sem promoção no Azure DevOps | O `app.yml` termina no PR de dev | "A promoção hoje é feita pelo workflow do GitHub" |
| Apply não aplica o plano revisado | O template refaz o `plan` e aplica (veja o R5) | "A aprovação é a última defesa; replanejo se algo mudou" |
| `docs/labs/08-azure-devops.md` | É citado no `infra.yml`, mas **não existe** | Lacuna de documentação a corrigir |
| Organização sem projeto da plataforma | Veja o R5: a service connection e o environment ainda não existem | "Está desenhado e escrito; a sessão C022 cria e roda de verdade" |

---

## 9. Como refazer sozinho (checklist)

- [ ] Responder o recall **sem consultar**.
- [ ] Passo 1: escrever o laço padrão, uma linha por etapa, sem olhar.
- [ ] Passo 2: montar o mapa etapa × arquivo × controle nas duas ferramentas **antes** de ver a minha tabela, incluindo onde divergem.
- [ ] Passo 3: três motivos para cada ferramenta.
- [ ] Passo 4: cinco tópicos e falar 2 minutos em inglês, sem ler.
- [ ] Pedir a revisão do mapa e gravar o inglês e o feedback.
