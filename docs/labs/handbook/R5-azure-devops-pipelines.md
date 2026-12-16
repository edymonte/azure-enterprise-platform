# R5 — Guia integrado de revisão visual e prática

> Fonte técnica: [guia original](https://github.com/edymonte/az400-reforcos/blob/main/relatorios/guia-sprint/R5-azure-devops-pipelines.md), blob 0150b581825e95fa68e8b9cd18b5977914118f96. Material histórico preservado abaixo; outputs, assinatura, storage e agenda antigos não são evidência atual. Em andamento: consulte o Handbook atualizado de R5; Apply real pendente.

## Arquitetura visual

![R5 arquitetura](assets/R5-architecture.svg)

**Como ler:** AzureCLI@2 + WIF → Plan stage → Environment lab → Deployment job. As setas representam a sequência lógica de revisão, não necessariamente tráfego.

**Roteiro de inspeção:** ADO → Service connections / Library / Pipelines / Environments → Approvals and checks.

**Decisão técnica:** Rejeição bloqueia deployment; Apply real pendente; identidade separada é melhoria.

O diagrama é didático; use os comandos e checkpoints abaixo para verificar o ambiente.

## Fluxo de decisões

[Mapa histórico complementar](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R5-fluxo-decisoes.svg)

O fluxo local abaixo permanece disponível sem depender da imagem externa.

## Sequência de prática

```mermaid
flowchart TD
 S0["Service Connection e WIF"]
 S1["Variable group e runtime"]
 S2["Plan e artifact"]
 S3["Environment e aprovação"]
 S4["Apply simulado"]
 S0 --> S1
 S1 --> S2
 S2 --> S3
 S3 --> S4
```

[Guia visual completo, com arquitetura e analogias](https://github.com/edymonte/az400-reforcos/blob/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/R5-azure-devops-com-controle.md)

## Antes de executar — atualização de segurança

Confirme tenant, subscription e recursos atuais com comandos de leitura. Não reutilize IDs ou nomes de storage históricos sem verificar. Não execute apply, destroy, force-unlock, alterações de rede/RBAC/OIDC ou deploy pago sem aprovação explícita. Plan pode adquirir lease e alterar metadados do backend; status pode inicializar state vazio. Não exponha state, tokens ou planos. Diagramas são ilustrações, não screenshots de execução. [R5 Handbook atualizado](../R5-azure-devops-e2e-handbook.md) prevalece sobre o cenário histórico abaixo.

## Roteiro técnico original (histórico)

# R5 — Azure DevOps: stages, templates, variáveis, service connection e aprovação

> **Guia visual complementar:** [abrir R5 — mapa mental, decisões e história](../guia-visual/R5-azure-devops-com-controle.md). Leia antes de iniciar o roteiro técnico.

> **English immersion — start with the story:** [Read R5 illustrated story (English)](../guia-visual/historias/R5-historia-e2e-en.md). Technical steps below remain in Portuguese.

![R5 illustrated E2E story in English](../guia-visual/assets/historias/R5-historia-e2e-en.jpg)


**Tempo:** cerca de 90 minutos · **Onde:** PowerShell e editor de texto · **Risco:** nenhum. O exercício de escrita fica num arquivo **local e ignorado pelo Git** (`portal\.data\drills\`). A leitura da organização do Azure DevOps é **opcional e só leitura**. **Nada é criado nem enviado.**

> **Legenda de evidência (leia antes):** este guia separa três tipos de afirmação.
> - **[Executado em 06/11/2026]**: eu rodei e vi a saída (leitura do repositório, leitura da organização do Azure DevOps e o checker do portal sobre arquivos temporários).
> - **[Do arquivo]**: está escrito no código do repositório, mas não foi executado.
> - **[Típico, não observado]**: comportamento conhecido do Azure DevOps que **não** reproduzi aqui. Confirme quando a organização tiver o projeto (sessão C022).

---

## 1. Resumo em 30 segundos

O pipeline do Azure DevOps da plataforma faz o mesmo que o workflow do GitHub: **Validate → Plan → Apply**, em que o Apply só roda numa execução manual e **espera uma aprovação** configurada no *environment*. A autenticação no Azure é por **service connection com federação de identidade (WIF)**, então não existe senha. O passo a passo do Terraform fica num **template de steps** reaproveitado por camada.

Neste bloco você **lê** esse pipeline linha por linha, liga cada conceito ao equivalente do GitHub Actions (R4) e depois **escreve um pipeline do zero**, sem copiar, até passar nas verificações estruturais.

Pergunta de entrevista: *"Walk me through an Azure DevOps pipeline that plans on pull requests and applies with an approval. How does it authenticate, and how do you reuse it across layers?"*

---

## 2. Antes de começar

| Item | Valor |
|---|---|
| Repositório | `C:\Projects\azure-enterprise-platform` |
| Pipeline real a ler | `pipelines/azure-devops/infra.yml` |
| Template real a ler | `pipelines/azure-devops/templates/terraform-layer.yml` |
| Arquivo que você vai escrever | `C:\Projects\aep-portal\portal\.data\drills\r5-infra-pipeline.yml` |
| Organização (leitura opcional) | `https://dev.azure.com/az400edilsonmontry` |
| Ferramenta opcional | `az` com a extensão `azure-devops` |

A pasta `drills` é a mesma do R4. Se não existir:
```powershell
New-Item -ItemType Directory -Force C:\Projects\aep-portal\portal\.data\drills | Out-Null
```

> **Lacuna encontrada:** o cabeçalho do `infra.yml` manda seguir `docs/labs/08-azure-devops.md` para criar a service connection, o variable group e o environment. **Esse arquivo não existe no repositório** [Executado em 06/11/2026]. Os nomes que o pipeline espera estão no passo 1.

---

## 3. Conceitos que você precisa entender

### 3.1 Stage, job e deployment job

| Termo | O que acrescenta |
|---|---|
| **stage** | Agrupa jobs. É a unidade de **dependência** (`dependsOn`), de **condição** e onde se pensa em aprovação |
| **job** | Roda os steps em **um agente** |
| **deployment job** | Um job que **mira um environment**: registra o histórico de deploys e **respeita as aprovações e checks** do environment. Tem estratégias (`runOnce`, `rolling`, `canary`) |

### 3.2 As três sintaxes de variável

| Sintaxe | Quando é avaliada | Uso típico |
|---|---|---|
| `${{ ... }}` | **Compilação** (antes de o pipeline rodar) | parâmetros, lógica de template, nome da service connection |
| `$( ... )` | **Execução**, logo antes de a task rodar | variáveis em scripts e inputs de task |
| `$[ ... ]` | **Execução**, expressão | condições e saídas de outros jobs |

### 3.3 Service connection com federação de identidade

É uma conexão do tipo *Azure Resource Manager* cujo service principal **confia no emissor do Azure DevOps** e num *subject* ligado àquela conexão. Não guarda segredo. Quem cria é um administrador do projeto, e **cada pipeline precisa ser autorizado** a usá-la (ou a conexão é aberta a todos). Aprovações e checks podem ser postos **na própria conexão**.

**Por que o nome dela tem de ser conhecido na compilação:** o Azure DevOps verifica se o pipeline está autorizado a usar a conexão **antes** de rodar. Um macro `$(...)` só existe em tempo de execução, então não serve. Por isso o arquivo real usa `${{ variables.serviceConnection }}`.

### 3.4 Onde ficam as aprovações

**Nos recursos, não no YAML:** environments, service connections, agent pools, variable groups e repositórios, em *Approvals and checks*. Um deployment job que mira o environment **espera** por elas antes de qualquer passo.

### 3.5 Equivalências com o GitHub Actions (R4)

| Necessidade | GitHub Actions | Azure DevOps |
|---|---|---|
| Rodar no pull request | `on.pull_request.paths` | `pr.paths.include` |
| Aprovação | environment com *required reviewers* | environment com *Approvals and checks* |
| Identidade sem segredo | credencial federada com subject `…:environment:lab` | service connection WIF |
| Reaproveitar | reusable workflow ou composite action | template de steps, jobs ou stages |
| Não rodar duas vezes no mesmo state | `concurrency` | *Exclusive lock* check no environment |

Em **ambos**, o lease do Terraform no blob continua sendo a proteção do state (R3).

---

## 4. Passo a passo

### Passo 1 — Ler o pipeline e o template

```mermaid
flowchart LR
 A["Passo 1 — Ler o pipeline e o template"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
cd C:\Projects\azure-enterprise-platform
Get-Content pipelines/azure-devops/infra.yml
Get-Content pipelines/azure-devops/templates/terraform-layer.yml
```

**O que o arquivo diz** [Do arquivo]:

```yaml
trigger: none
pr:
  branches: { include: [main] }
  paths:    { include: [infra/*] }

variables:
  - group: mfs-lab-common
  - name: serviceConnection
    value: sc-mfs-lab-wif

stages:
  - stage: Validate          # fmt + validate, sem credencial
  - stage: Plan              # dependsOn: Validate; usa o template
  - stage: Apply             # dependsOn: Plan
    condition: and(succeeded(), ne('${{ parameters.action }}', 'plan'), ne(variables['Build.Reason'], 'PullRequest'))
    jobs:
      - deployment: apply
        environment: mfs-lab     # as aprovações ficam neste environment
```

Nomes que o pipeline **espera encontrar** na organização [Do arquivo]:

| Recurso | Nome |
|---|---|
| Service connection (ARM, WIF) | `sc-mfs-lab-wif` |
| Variable group | `mfs-lab-common` (`TF_STATE_RG`, `TF_STATE_SA`, `ALERT_EMAIL`, `OPERATOR_IP_RANGES`, `NAME_SUFFIX`) |
| Environment | `mfs-lab` (com *Approvals and checks*) |

**Como o template entrega o token ao Terraform** [Do arquivo]: a task `AzureCLI@2` com `addSpnToEnvironment: true` expõe `$idToken`, `$servicePrincipalId` e `$tenantId`. O script exporta `ARM_USE_OIDC`, `ARM_OIDC_TOKEN`, `ARM_CLIENT_ID` e `ARM_TENANT_ID` e roda `init` e `plan` (e `apply` quando a ação não é `plan`).

**Responda (a sua tentativa), antes de ver a minha:**

| Pergunta | Resposta de referência |
|---|---|
| (1) Ordem dos stages e o que cada um faz? | Validate (fmt e validate, sem credencial) → Plan (template, ação `plan`) → Apply (deployment job, só quando a ação não é `plan` e não é PR) |
| (2) Onde acontece a aprovação? | No *Approvals and checks* do environment `mfs-lab`: o job espera antes de qualquer passo |
| (3) Por que `serviceConnection` entra como `${{ variables.serviceConnection }}` e não `$(serviceConnection)`? | O input `azureSubscription` precisa ser conhecido na compilação para o Azure DevOps verificar a autorização; macro só existe na execução |
| (4) Como o template entrega o token federado ao Terraform? | `AzureCLI@2` com `addSpnToEnvironment` expõe `$idToken`, `$servicePrincipalId` e `$tenantId`; o script exporta as variáveis `ARM_*` |

**Duas observações do arquivo que valem em entrevista** [Do arquivo]:
- O `plan` do template **não usa `-lock=false`**: no Azure DevOps o plano do pull request **pega o lock do state**. No GitHub, o plan do PR usa `-lock=false` (R4).
- O Apply **gera um plano novo** (`plan -out=tfplan` e `apply tfplan` no mesmo passo) em vez de aplicar o plano que o Plan mostrou. Por isso a aprovação é a última defesa, e vale revisar de novo se algo mudou entre os dois.

---

### Passo 2 — Tabela de equivalências (GitHub ↔ Azure DevOps)

```mermaid
flowchart LR
 A["Passo 2 — Tabela de equivalências (GitHub ↔ Azure DevOps)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


Escreva **sem olhar a seção 3.5** uma tabela de cinco linhas: gatilho no PR, aprovação, identidade sem segredo, reaproveitamento e como evitar duas execuções no mesmo state. Uma coluna por plataforma, usando o que você viu nos dois repositórios.

**Pistas, em ordem:** *reuso: reusable workflow e composite action versus templates* → *concorrência: concurrency group versus Exclusive lock check no environment*.

A resposta de referência é a tabela da seção 3.5.

---

### Passo 3 — Escrever um pipeline do zero (passo solo)

```mermaid
flowchart LR
 A["Passo 3 — Escrever um pipeline do zero (passo solo)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**Crie `portal\.data\drills\r5-infra-pipeline.yml` sem copiar o `infra.yml`.**

Requisitos:
1. Um stage **Plan** e um stage **Apply** que **depende** do Plan.
2. **Variáveis** com um variable group.
3. Steps **reaproveitados por um template com parâmetros**.
4. A **service connection** referenciada por nome ou por variável de compilação, **nunca um segredo**.
5. O Apply é um **deployment job** que mira um **environment**.

Dicas, na ordem: *como se declaram os stages e a dependência?* → *como entram o variable group e a variável da conexão?* → *como reaproveitar steps?* → *onde entra a aprovação?*

**Verifique com o checker** (pelo portal, ou direto):
```powershell
$env:PORTAL_DATA_DIR = 'C:\Projects\aep-portal\portal\.data'
$env:PORTAL_SESSION_ID = 'R5'
cd C:\Projects\azure-enterprise-platform
node C:\Projects\aep-portal\portal\checkers\sprint-r5-ado.js
```

O checker confere **a estrutura**, não a execução:

| Critério | O que ele exige |
|---|---|
| `drill-stages` | stages Plan e Apply, e o Apply com `dependsOn: Plan` |
| `drill-template` | um `- template:` com `parameters:` |
| `drill-variables` | um `group:` na lista `variables:` e variáveis usadas com `${{ }}` ou `$( )` |
| `drill-service-connection` | uma referência à service connection e **nenhum valor parecido com segredo** |
| `drill-approval-gate` | o Apply é um `deployment` com `environment` |

**Resultado do gabarito no checker real** [Executado em 06/11/2026, em pasta temporária, sem tocar nos seus dados]:
```
pass - Drill structure evaluated.
  drill-stages               PASS  stages: Plan → Apply; Apply dependsOn: Plan
  drill-template             PASS  templates/terraform-layer.yml (layer, action, serviceConnection)
  drill-variables            PASS  variable group: mfs-lab-common; variables referenced: yes
  drill-service-connection   PASS  parameter serviceConnection: ${{ variables.serviceConnection }}
  drill-approval-gate        PASS  Apply → deployment apply on environment mfs-lab
```

**Gabarito:** o final deste arquivo. **Só abra depois de tentar.** Depois, peça a revisão do YAML (o agente `revisor-yaml` aponta achados e pistas, sem reescrever o seu arquivo).

---

### Passo 4 — Opcional: ler a organização real (só leitura)

```mermaid
flowchart LR
 A["Passo 4 — Opcional: ler a organização real (só leitura)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
az devops project list --org https://dev.azure.com/az400edilsonmontry --query "value[].name" -o tsv
```

**Saída que obtive** [Executado em 06/11/2026]:
```
Package Management with Azure Artifacts
az400Preparation
PartsUnlimited
lab-gitflow
Configuring Pipelines as Code with YAML
```

**Como interpretar:** a organização existe, mas **não há projeto desta plataforma**. Portanto a service connection `sc-mfs-lab-wif`, o variable group `mfs-lab-common` e o environment `mfs-lab` **ainda não existem**. Isso é **bloqueio de ambiente, não erro seu**. Registre assim no portal: *"bloqueado pelo ambiente: ainda não há projeto; a sessão C022 cria"*. Escreva o que você teria conferido.

Se algum dia houver o projeto, os comandos de leitura seriam [Típico, não observado]:
```powershell
az devops service-endpoint list --org https://dev.azure.com/az400edilsonmontry -p <projeto> --query "[].{name:name, scheme:authorization.scheme}" -o table
```
`WorkloadIdentityFederation` é o esquema que você quer ver. `ServicePrincipal` significa que há um segredo.

> Não toque no quadro, nos work items nem nos pipelines dos projetos existentes. Este passo só lista.

---

### Passo 5 — Break/fix: o apply que rodou cedo (local)

```mermaid
flowchart LR
 A["Passo 5 — Break/fix: o apply que rodou cedo (local)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


1. No **seu** arquivo, troque no Apply `dependsOn: Plan` por `dependsOn: []` e **remova** a linha `condition`.
2. **Preveja** o que acontece no próximo PR e escreva.
3. Rode o checker de novo.
4. **Restaure** o arquivo.

**Resultado no checker real** [Executado em 06/11/2026, em pasta temporária]:
```
fail - Drill structure evaluated.
  drill-stages               FAIL  stages: Plan → Apply; Apply dependsOn: (not set)
  drill-template             PASS
  drill-variables            PASS
  drill-service-connection   PASS
  drill-approval-gate        PASS
```

**O que isso ensina:**
- Sem `dependsOn: Plan`, o Apply começa **em paralelo** com o Plan. Sem a `condition`, ele também começa em **builds de PR**, e só pararia na aprovação do environment.
- **O checker só pega o `dependsOn`**: ele **não** acusa a `condition` removida. Por isso o passo pede a sua **previsão escrita**: a defesa em camadas (`dependsOn`, `condition` e aprovação) é o que a explicação precisa mostrar. **A aprovação é a última linha de defesa, não a única.**

---

## 5. Perguntas de recall (estude as respostas)

1. **Stage, job e deployment job: o que cada um acrescenta?**
   Stage agrupa jobs e é a unidade de aprovações, condições e `dependsOn`. Job roda steps em um agente. Deployment job mira um environment, registra deploys e respeita as aprovações e checks, com estratégias (`runOnce`, `rolling`, `canary`).
2. **`${{ }}`, `$( )` e `$[ ]`: quando cada um é avaliado?**
   `${{ }}` na compilação (parâmetros e lógica de template). `$( )` macro, na execução, logo antes da task. `$[ ]` expressão de execução, para condições e saídas de outros jobs.
3. **O que é uma service connection com WIF e quem autoriza o pipeline a usá-la?**
   Uma conexão ARM cujo service principal confia no emissor do Azure DevOps e num subject ligado à conexão, sem segredo. Um admin do projeto cria; cada pipeline precisa ser autorizado (ou a conexão é aberta a todos), e dá para pôr aprovações e checks na conexão.
4. **Onde ficam as aprovações no Azure DevOps?**
   Nos recursos, não no YAML: environments, service connections, agent pools, variable groups e repositórios, em *Approvals and checks*. O deployment job que mira o environment espera por elas.

---

## 6. Critérios de conclusão (o portal confere)

| Critério | Como se prova |
|---|---|
| `drill-stages` | Plan e Apply, com o Apply dependendo do Plan (automático) |
| `drill-template` | steps reaproveitados por template com parâmetros (automático) |
| `drill-variables` | variable group e variáveis usadas (automático) |
| `drill-service-connection` | acesso por service connection, sem segredo (automático) |
| `drill-approval-gate` | Apply como deployment job num environment (automático) |
| `recall-recorded` | 4 respostas |
| `attempts-recorded` | uma tentativa por passo |
| `yaml-reviewed` | seu YAML revisado e a tabela de equivalências conferida |
| `english-answer` | 60–90 s em inglês |
| `feedback-recorded` | notas, lacunas e próximo passo |

---

## 7. Explique em inglês

**Pergunta:** *"Walk me through an Azure DevOps pipeline that plans on pull requests and applies with an approval. How does it authenticate, and how do you reuse it across layers?"*

**Resposta modelo:**
> "The pipeline has three stages. Validate runs fmt and validate with no credentials. Plan runs a steps template with the layer as a parameter, so every layer reuses the same code. Apply is a deployment job on the mfs-lab environment, and it only runs on a manual run, never on a PR. The approval is configured on the environment under Approvals and checks, not in YAML. Authentication uses a service connection with workload identity federation, so there's no secret; AzureCLI hands the federated token to Terraform. The connection name is a compile-time value because Azure DevOps authorizes the pipeline to use it before the run starts."

**Acompanhamento:** *Why must the service connection name be known at compile time?* · *Where do you configure the approval?*

**Vocabulário:** *stage* · *deployment job* · *service connection* · *workload identity federation* · *variable group* · *to authorize a pipeline* · *approvals and checks*.

---

## 8. Erros comuns

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Pipeline recusado: a service connection "não foi encontrada ou não foi autorizada" [Típico, não observado] | A conexão não existe no projeto ou o pipeline não foi autorizado a usá-la | Criar a conexão com o nome esperado e autorizar o pipeline |
| Erro de conexão ao usar `$(serviceConnection)` [Típico, não observado] | Macro não é resolvida na compilação | Usar `${{ variables.serviceConnection }}` |
| Apply começa junto com o Plan | `dependsOn: []` ou falta de `dependsOn` | `dependsOn: Plan` e a `condition` que exclui PR |
| Apply roda sem pedir aprovação | O job não é `deployment` ou o environment não tem *Approvals* | Conferir o environment `mfs-lab` |
| Variable group não encontrado [Típico, não observado] | O grupo `mfs-lab-common` não existe ou não está autorizado | Criar e autorizar |
| O YAML não é lido pelo checker | Indentação com tab | Usar 2 espaços |
| `az devops` falha | Extensão ausente ou sem login | `az extension add --name azure-devops` e `az login` |

---

## 9. Como refazer sozinho (checklist)

- [ ] Responder o recall **sem consultar**.
- [ ] Passo 1: ler `infra.yml` e o template e responder as 4 perguntas por escrito.
- [ ] Passo 2: montar a tabela de equivalências sem olhar a minha.
- [ ] Passo 3: **escrever o YAML do zero**; rodar o checker até os 5 critérios passarem.
- [ ] Passo 4 (opcional): listar a organização e registrar o bloqueio de ambiente.
- [ ] Passo 5: quebrar, prever, ver o vermelho, explicar o que o checker **não** pega e restaurar.
- [ ] Pedir a revisão do YAML e gravar o inglês e o feedback.

---

## Gabarito do passo 3 (só depois de tentar)

```yaml
trigger: none
pr:
  paths:
    include: [infra/*]
variables:
  - group: mfs-lab-common
  - name: serviceConnection
    value: sc-mfs-lab-wif
pool:
  vmImage: ubuntu-latest
stages:
  - stage: Plan
    jobs:
      - job: plan
        steps:
          - template: templates/terraform-layer.yml
            parameters:
              layer: 10-foundation
              action: plan
              serviceConnection: ${{ variables.serviceConnection }}
  - stage: Apply
    dependsOn: Plan
    condition: and(succeeded(), ne(variables['Build.Reason'], 'PullRequest'))
    jobs:
      - deployment: apply
        environment: mfs-lab
        strategy:
          runOnce:
            deploy:
              steps:
                - checkout: self
                - template: templates/terraform-layer.yml
                  parameters:
                    layer: 10-foundation
                    action: apply
                    serviceConnection: ${{ variables.serviceConnection }}
```

Este arquivo passou nos cinco critérios do checker em 06/11/2026. Ele é **um** jeito de resolver; o seu pode ser diferente e igualmente certo.
