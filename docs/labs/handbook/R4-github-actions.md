# R4 — Guia integrado de revisão visual e prática

> Fonte técnica: [guia original](https://github.com/edymonte/az400-reforcos/blob/main/relatorios/guia-sprint/R4-github-actions.md), blob a73b022c009e1c9eb5e8daa0180c819f9dae89e6. Material histórico preservado abaixo; outputs, assinatura, storage e agenda antigos não são evidência atual. Reforço já percorrido na jornada; repetir para autonomia.

## Arquitetura visual

![R4 arquitetura](assets/R4-architecture.svg)

**Como ler:** GitHub workflow → Microsoft Entra → Terraform Plan → Apply job. As setas representam a sequência lógica de revisão, não necessariamente tráfego.

**Roteiro de inspeção:** GitHub → Actions / Settings → Environments; Entra → App registrations → Federated credentials.

**Decisão técnica:** Apply exige nova autenticação no job; não confundir aprovação com RBAC.

O diagrama é didático; use os comandos e checkpoints abaixo para verificar o ambiente.

## Fluxo de decisões

[Mapa histórico complementar](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R4-fluxo-decisoes.png)

O fluxo local abaixo permanece disponível sem depender da imagem externa.

## Sequência de prática

```mermaid
flowchart TD
 S0["Workflow real"]
 S1["Issuer, subject e audience"]
 S2["Escrever YAML local"]
 S3["Break/fix: id-token"]
 S0 --> S1
 S1 --> S2
 S2 --> S3
```

[Guia visual completo, com arquitetura e analogias](https://github.com/edymonte/az400-reforcos/blob/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/R4-pipeline-segura.md)

## Antes de executar — atualização de segurança

Confirme tenant, subscription e recursos atuais com comandos de leitura. Não reutilize IDs ou nomes de storage históricos sem verificar. Não execute apply, destroy, force-unlock, alterações de rede/RBAC/OIDC ou deploy pago sem aprovação explícita. Plan pode adquirir lease e alterar metadados do backend; status pode inicializar state vazio. Não exponha state, tokens ou planos. Diagramas são ilustrações, não screenshots de execução. 

## Roteiro técnico original (histórico)

# R4 — GitHub Actions: YAML, gatilhos, jobs, OIDC, environments e aprovações

**Tempo:** cerca de 90 minutos · **Onde:** PowerShell e editor de texto · **Risco:** nenhum. O exercício de escrita fica num arquivo **local e ignorado pelo Git** (`portal\.data\drills\`). **Nada é enviado ao GitHub.**

---

## 1. Resumo em 30 segundos

Você vai **ler** o workflow real da plataforma linha por linha, ligar cada job ao **subject OIDC** que ele apresenta ao Azure e depois **escrever um workflow de plan/apply do zero**, sem copiar. O objetivo: conseguir explicar como se faz deploy no Azure **sem guardar nenhum segredo** e como se **impede um apply sem revisão**.

Pergunta de entrevista: *"How do you deploy to Azure from GitHub Actions without storing a secret, and how do you stop an unreviewed apply?"*

---

## 2. Antes de começar

| Item | Valor |
|---|---|
| Ferramenta | `gh` logado como `edymonte` |
| Repositório | `edymonte/azure-enterprise-platform` |
| Arquivo real a ler | `.github/workflows/infra.yml` |
| Arquivo que você vai escrever | `C:\Projects\aep-portal\portal\.data\drills\r4-infra-plan.yml` |

A pasta `drills` **não existe** até você criá-la:
```powershell
New-Item -ItemType Directory -Force C:\Projects\aep-portal\portal\.data\drills | Out-Null
```

---

## 3. Conceitos que você precisa entender

### 3.1 Como o OIDC dispensa o segredo

```
 job do GitHub                GitHub                      Entra ID                Azure
      │  1. "preciso de token"   │                           │                      │
      ├─────────────────────────►│  (exige id-token: write)  │                      │
      │  2. token curto assinado │                           │                      │
      │◄─────────────────────────┤                           │                      │
      │  3. apresenta o token ───────────────────────────────►│                      │
      │                          │   4. confere issuer, audience e subject          │
      │                          │      contra a federated credential da app        │
      │  5. token do Azure ◄─────────────────────────────────┤                      │
      │  6. usa o token ──────────────────────────────────────────────────────────►│
```

O Entra compara **três coisas** do token:

| Campo | Valor aqui |
|---|---|
| **Issuer** | `https://token.actions.githubusercontent.com` |
| **Audience** | `api://AzureADTokenExchange` |
| **Subject** | `repo:edymonte/azure-enterprise-platform:<contexto>` |

O **subject muda conforme o contexto do job**:

| Contexto do job | Subject apresentado |
|---|---|
| Pull request | `repo:…:pull_request` |
| Push na main | `repo:…:ref:refs/heads/main` |
| Job com `environment: lab` | `repo:…:environment:lab` |

Se o subject que o GitHub envia **não bate** com nenhuma credencial federada, o login falha com `AADSTS700213`. É exatamente o incidente aberto da sessão **C003**.

### 3.2 Environment: o que ele dá a mais que um job comum
- **Revisores obrigatórios**: o job espera aprovação antes de qualquer passo.
- Restrição de branch, secrets e variáveis próprios.
- Histórico de deploys.
- E um **subject OIDC diferente**: o Azure pode confiar **só em jobs aprovados** para aplicar.

### 3.3 Job, step, needs e matrix

| Termo | Faz o quê |
|---|---|
| **job** | roda no seu próprio runner |
| **step** | roda em ordem dentro do job |
| **needs** | faz um job esperar (e ler saídas de) outro |
| **matrix** | repete o job para vários valores (um plan por camada) |

---

## 4. Passo a passo

### Passo 1 — Ler o workflow real

```mermaid
flowchart LR
 A["Passo 1 — Ler o workflow real"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
cd C:\Projects\azure-enterprise-platform
Get-Content .github/workflows/infra.yml
gh api repos/edymonte/azure-enterprise-platform/environments --jq ".environments[] | {name, rules: [.protection_rules[].type]}"
```

**Leitura guiada (as partes que importam):**

```yaml
on:
  pull_request:
    paths: ['infra/**']        # só dispara se algo em infra/ mudou
  workflow_dispatch:           # e também por clique manual, com inputs
    inputs:
      layer:  {type: choice, options: [10-foundation, 20-governance, 30-data, 40-aks, 50-edge, 60-observability]}
      action: {type: choice, options: [plan, apply, destroy], default: plan}

permissions:
  id-token: write              # permite pedir o token OIDC (sem segredo)
  contents: read               # permissões explícitas zeram o resto; o checkout precisa disto
  pull-requests: write         # para comentar o resumo do plan no PR

env:
  ARM_USE_OIDC: 'true'         # o provider azurerm usa OIDC
  ARM_CLIENT_ID: ${{ vars.AZURE_CLIENT_ID }}   # ids públicos, vindos de variáveis (não de secrets)
```

**Job `plan`** (no pull request):
- `if: github.event_name == 'pull_request'`: só roda em PR.
- `matrix.layer: [10-foundation, 20-governance, 30-data, 40-aks]`: um plan por camada.
- `terraform plan … -lock=false`: **só leitura**, não disputa o lock com um apply.
- O último passo comenta o resumo do plan no PR.

**Job `run`** (execução manual):
- `if: github.event_name == 'workflow_dispatch'`: só por clique.
- `environment: lab`: **o portão de aprovação**.
- `concurrency: tfstate-${{ inputs.layer }}`: **fila por camada**.

**Saída do `gh api`:**
```
{"name":"lab","rules":["required_reviewers"]}
```
O ambiente `lab` **tem revisores obrigatórios**.

**Responda (a sua tentativa):**

| Pergunta | Resposta |
|---|---|
| (1) Qual job roda no PR e qual na execução manual? | `plan` no `pull_request`; `run` no `workflow_dispatch` |
| (2) Onde acontece a aprovação? | No `environment: lab`, com revisores obrigatórios: o job espera antes de qualquer passo |
| (3) Qual subject cada job apresenta? | `plan` → `…:pull_request`; `run` → `…:environment:lab` |
| (4) Por que o job `run` tem concurrency? | Para enfileirar no GitHub as execuções da mesma camada (mesma chave de concurrency). Isso não substitui o lock do backend, que continua protegendo o state; e o job `plan`, com `-lock=false`, nem participa dele |

---

### Passo 2 — Ligar cada subject à credencial federada

```mermaid
flowchart LR
 A["Passo 2 — Ligar cada subject à credencial federada"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
$clientId = gh variable get AZURE_CLIENT_ID -R edymonte/azure-enterprise-platform
$clientId
az ad app federated-credential list --id $clientId --query "[].{name:name, subject:subject}" -o table
```

**Saída que obtive:**
```
0659eb59-0dcc-48a5-b843-2c11fdc2eabc

Name                 Subject
github-env-lab       repo:edymonte/azure-enterprise-platform:environment:lab
github-pull-request  repo:edymonte/azure-enterprise-platform:pull_request
github-main-branch   repo:edymonte/azure-enterprise-platform:ref:refs/heads/main
```

**Como interpretar:** o `AZURE_CLIENT_ID` do repositório é o `appId` de `app-mfs-github-actions`. Cada linha da tabela corresponde a um contexto:

| Credencial | Job que a usa |
|---|---|
| `github-pull-request` | `plan` |
| `github-main-branch` | push na `main` |
| `github-env-lab` | `run` |

Guarde esta tabela: o **R6** parte dela.

---

### Passo 3 — Escrever um workflow do zero (passo solo)

```mermaid
flowchart LR
 A["Passo 3 — Escrever um workflow do zero (passo solo)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**Crie o arquivo `portal\.data\drills\r4-infra-plan.yml` sem copiar o `infra.yml`.**

Requisitos:
1. **plan** em pull requests que mexem em `infra/`.
2. **Execução manual** com um input `layer`.
3. **OIDC**: sem client secret e sem JSON de credenciais.
4. Um job **apply** que **depende** do plan, roda **só na execução manual** e usa `environment: lab`.

Dicas, na ordem: *quais são os gatilhos?* → *quais permissões o OIDC exige?* → *como um job espera outro?* → *como restringir um job ao evento manual?* → *onde entra a aprovação?*

**Verifique com o checker** (rodar pelo portal, ou direto):
```powershell
$env:PORTAL_DATA_DIR = 'C:\Projects\aep-portal\portal\.data'
$env:PORTAL_SESSION_ID = 'R4'
cd C:\Projects\azure-enterprise-platform
node C:\Projects\aep-portal\portal\checkers\sprint-r4-github.js
```

O checker confere **a estrutura**, não a execução:

| Critério | O que ele exige |
|---|---|
| `drill-triggers` | `pull_request` com `paths` em `infra/` **e** `workflow_dispatch` |
| `drill-oidc` | `id-token: write` e **nenhum** valor parecido com segredo |
| `drill-gated-apply` | um job com `terraform apply`, `needs`, `environment` e `if` só para a execução manual |

**Gabarito:** o final deste arquivo. **Só abra depois de tentar.**

---

### Passo 4 — Break/fix: tirar a permissão do token

```mermaid
flowchart LR
 A["Passo 4 — Break/fix: tirar a permissão do token"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


1. No **seu** arquivo, **remova** a linha `id-token: write` e salve.
2. Rode o checker de novo: `drill-oidc` fica **vermelho**.
3. **Escreva** que erro uma execução real mostraria e em qual passo.
4. **Restaure** a linha.

**O que observei (checker real):**
```
drill-oidc  FAIL   id-token: write at (nowhere)
                   → Add permissions: id-token: write (and contents: read).
```

**Erro numa execução real:** o passo de login falha com
`Unable to get ACTIONS_ID_TOKEN_REQUEST_URL env variable` / `Failed to get an OIDC token`.

**Pegadinha:** como as `permissions` são explícitas, **todo escopo não listado cai para `none`**. Por isso `contents: read` precisa continuar, ou o `actions/checkout` falha.

---

## 5. Perguntas de recall (estude as respostas)

1. **Quais eventos disparam um workflow e como restringir `pull_request` a `infra/`?**
   `push`, `pull_request`, `workflow_dispatch`, `schedule`, `workflow_call`… Restringe-se com `paths: ['infra/**']` dentro do evento.
2. **O que faz `permissions: id-token: write` e o que o Entra confere no token?**
   Deixa o job pedir um token OIDC ao GitHub. O Entra confere issuer, audience e subject contra uma credencial federada da app.
3. **O que um environment dá que um job comum não dá?**
   Revisores obrigatórios, espera, restrição de branch, secrets e variáveis próprios, histórico e outro subject OIDC.
4. **`jobs`, `steps`, `needs` e `matrix`?**
   Job roda num runner; steps rodam em ordem; `needs` faz um job esperar outro; `matrix` abre o job em vários valores.

---

## 6. Critérios de conclusão (o portal confere)

| Critério | Como se prova |
|---|---|
| `drill-triggers` | gatilhos corretos no **seu** arquivo (automático) |
| `drill-oidc` | OIDC sem segredo (automático) |
| `drill-gated-apply` | apply com `needs`, só manual e `environment` (automático) |
| `lab-environment-protected` | o ambiente `lab` tem revisores obrigatórios (automático) |
| `recall-recorded` | 4 respostas antes das soluções |
| `attempts-recorded` | uma tentativa por passo |
| `yaml-reviewed` | seu YAML revisado (achados corrigidos ou explicados) |
| `english-answer` | 60–90 s em inglês |
| `feedback-recorded` | notas, lacunas e próximo passo |

> **Mudar as regras do ambiente `lab` no GitHub é uma mudança no repositório.** Faça só com a sua decisão. Hoje ele já tem revisores obrigatórios, então nada precisa mudar.

---

## 7. Explique em inglês

**Pergunta:** *"How do you deploy to Azure from GitHub Actions without storing a secret, and how do you stop an unreviewed apply?"*

**Resposta modelo:**
> "We use OIDC. The workflow asks GitHub for a short-lived token with id-token write, and Entra exchanges it for an Azure token because the app registration has a federated credential that trusts that issuer, audience and subject. For example, pull requests for plan and the lab environment for apply. There is no secret to leak or rotate. Pull requests only run a read-only plan; apply runs on a manual dispatch in a job bound to the lab environment, which has required reviewers, and a concurrency group queues runs on the same state."

**Acompanhamento:** *What exactly does Azure compare in the token?* · *What happens to a plan running at the same time as an apply?*

**Vocabulário:** *federated credential* · *short-lived token* · *required reviewers* · *to queue* · *read-only* · *to rotate a secret*.

---

## 8. Erros comuns

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| `AADSTS700213` no login | O subject do token não bate com nenhuma credencial federada | Comparar o subject real do job com o passo 2 |
| `Unable to get ACTIONS_ID_TOKEN_REQUEST_URL` | Falta `id-token: write` | Adicionar a permissão |
| `checkout` falha depois de adicionar `permissions` | Faltou `contents: read` | Listá-lo explicitamente |
| O apply roda sem pedir aprovação | O job não tem `environment:`, ou o ambiente não tem revisores | Conferir o passo 1 |
| O YAML não é lido pelo checker | Erro de indentação | Usar 2 espaços, nunca tabs |

---

## 9. Como refazer sozinho (checklist)

- [ ] Responder o recall **sem consultar**.
- [ ] Passo 1: ler o `infra.yml` e responder as 4 perguntas por escrito.
- [ ] Passo 2: montar a tabela subject → job sem olhar a minha.
- [ ] Passo 3: **escrever o YAML do zero**; rodar o checker até os 3 critérios passarem.
- [ ] Passo 4: quebrar, ver vermelho, explicar o erro e restaurar.
- [ ] Pedir a revisão do YAML e gravar o inglês e o feedback.

---

## Gabarito do passo 3 (só depois de tentar)

```yaml
name: infra-drill

on:
  pull_request:
    paths: ['infra/**']
  workflow_dispatch:
    inputs:
      layer:
        type: string
        default: 10-foundation

permissions:
  id-token: write   # pede o token OIDC (sem segredo)
  contents: read    # permissões explícitas zeram o resto; o checkout precisa disto

env:
  ARM_USE_OIDC: 'true'
  ARM_CLIENT_ID: ${{ vars.AZURE_CLIENT_ID }}
  ARM_TENANT_ID: ${{ vars.AZURE_TENANT_ID }}
  ARM_SUBSCRIPTION_ID: ${{ vars.AZURE_SUBSCRIPTION_ID }}

jobs:
  plan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
      - run: terraform -chdir=infra/terraform/10-foundation init -input=false
      - run: terraform -chdir=infra/terraform/10-foundation plan -input=false

  apply:
    needs: plan
    if: github.event_name == 'workflow_dispatch'
    runs-on: ubuntu-latest
    environment: lab          # portão de aprovação; o subject vira environment:lab
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
      - run: terraform -chdir=infra/terraform/${{ inputs.layer }} init -input=false
      - run: terraform -chdir=infra/terraform/${{ inputs.layer }} apply -input=false -auto-approve
```

Este arquivo passou nos quatro critérios do checker hoje. Ele é **um** jeito de resolver; o seu pode ser diferente e igualmente certo.
