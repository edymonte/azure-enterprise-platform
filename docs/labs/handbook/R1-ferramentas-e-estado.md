# R1 — Guia integrado de revisão visual e prática

> Fonte técnica: [guia original](https://github.com/edymonte/az400-reforcos/blob/main/relatorios/guia-sprint/R1-ferramentas-e-estado.md), blob 9777d55be19deb3ca1cb19e21447dc02e70f6018. Material histórico preservado abaixo; outputs, assinatura, storage e agenda antigos não são evidência atual. Reforço já percorrido na jornada; repetir para autonomia.

## Arquitetura visual

![R1 arquitetura](assets/R1-architecture.svg)

**Como ler:** Azure CLI → Terraform → Azure Resource Manager → Blob backend. As setas representam a sequência lógica de revisão, não necessariamente tráfego.

**Roteiro de inspeção:** Azure Portal → Subscriptions → Resource groups; Storage → Containers.

**Decisão técnica:** Não confundir subscriptions de mesmo nome; comparar IDs.

O diagrama é didático; use os comandos e checkpoints abaixo para verificar o ambiente.

## Fluxo de decisões

[Mapa histórico complementar](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R1-fluxo-decisoes.png)

O fluxo local abaixo permanece disponível sem depender da imagem externa.

## Sequência de prática

```mermaid
flowchart TD
 S0["Ferramentas e identidade"]
 S1["Inventário das camadas"]
 S2["Resource groups e state"]
 S3["Registrar lacunas"]
 S0 --> S1
 S1 --> S2
 S2 --> S3
```

[Guia visual completo, com arquitetura e analogias](https://github.com/edymonte/az400-reforcos/blob/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/R1-entenda-a-plataforma.md)

## Antes de executar — atualização de segurança

Confirme tenant, subscription e recursos atuais com comandos de leitura. Não reutilize IDs ou nomes de storage históricos sem verificar. Não execute apply, destroy, force-unlock, alterações de rede/RBAC/OIDC ou deploy pago sem aprovação explícita. Plan pode adquirir lease e alterar metadados do backend; status pode inicializar state vazio. Não exponha state, tokens ou planos. Diagramas são ilustrações, não screenshots de execução. 

## Roteiro técnico original (histórico)

# R1 — Diagnóstico: ferramentas, identidade e estado implantado

**Tempo:** cerca de 90 minutos · **Onde:** PowerShell, em `C:\Projects\azure-enterprise-platform` · **Risco:** nenhum recurso é alterado (veja o aviso na seção 2).

---

## 1. Resumo em 30 segundos

No primeiro dia num cliente você **não muda nada antes de saber três coisas**:
1. As suas ferramentas funcionam.
2. Você está logado com a **identidade certa**, na **assinatura certa**.
3. O que está **de fato implantado** e o que existe **só como código**.

Pular isso é como engenheiros aplicam mudanças na assinatura errada. É também a resposta à pergunta de entrevista mais comum: *"Walk me through the platform you operate."*

**Ao final deste bloco você consegue dizer, sem consultar:** quais são as camadas, o que cada uma faz, quais estão implantadas e onde o Terraform guarda o estado.

---

## 2. Antes de começar

| Item | Valor |
|---|---|
| Terminal | PowerShell 7 |
| Pasta | `C:\Projects\azure-enterprise-platform` |
| Login do Azure CLI | `edilson.devops@outlook.com`, assinatura `sub-mfs-platform-lab` |
| Login do GitHub CLI | `edymonte` |

> **Aviso importante (correção do relatório anterior).** O comando `./scripts/azp.ps1 status` faz `terraform init` em cada camada. Ao rodá-lo hoje, ele **criou blobs de state vazios** para `30-data` a `70-datadog` (4 versões cada, às 21:13 UTC). Isso não cria recurso nem custa nada, mas **não é 100% somente leitura**. Se você rodar de novo, não cria nada novo, porque os blobs já existem.

---

## 3. Conceitos que você precisa entender

### 3.1 A plataforma é feita de camadas

O Terraform está dividido em **camadas** (pastas). Cada uma tem o **seu próprio arquivo de state**. Assim, uma mudança em identidade não consegue quebrar o plano da rede.

```
00-bootstrap      guarda o storage do state   (state LOCAL: precisa existir antes do remoto)
05-identity       identidades dos pipelines (OIDC), papéis
10-foundation     rede hub e spoke, DNS privado, Log Analytics
20-governance     Azure Policy e Defender (proteções)
30-data           SQL, Key Vault, endpoints privados      (só código, não implantada)
40-aks            cluster Kubernetes                       (só código, não implantada)
50-edge           Front Door, WAF, DNS                     (só código, não implantada)
60-observability  monitoramento                            (só código, não implantada)
70-datadog        integração com Datadog                   (só código, não implantada)
```

Por que as camadas caras (30 a 70) ficam desligadas? **Custo.** Elas são aplicadas só na sessão que as usa e destruídas no fim.

### 3.2 Onde mora o state

Um **blob por camada** (`10-foundation.tfstate`, por exemplo) no container `tfstate` do storage `stmfstfstateadodd`, dentro de `rg-mfs-tfstate`. O acesso é por **Entra ID** (login). As chaves de acesso (*shared keys*) estão **desativadas**.

### 3.3 Duas assinaturas com o mesmo nome

Isto já aconteceu aqui: havia duas "Azure subscription 1" em tenants diferentes. **Regra:** use sempre o **ID** da assinatura (`26e19954-…`) e confira com `az account show` antes de qualquer mudança.

---

## 4. Passo a passo

### Passo 1 — Ferramentas e identidade

```mermaid
flowchart LR
 A["Passo 1 — Ferramentas e identidade"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**Objetivo:** provar que as ferramentas funcionam e que você está na conta certa.

```powershell
(az version -o json | ConvertFrom-Json).'azure-cli'
terraform version
gh auth status
git --version
az account show --query "{subscription:name, subId:id, user:user.name}" -o table
```

**Saída que obtive:**
```
2.87.0
Terraform v1.15.7
✓ Logged in to github.com account edymonte (keyring)
  - Token scopes: 'delete_repo', 'gist', 'read:org', 'repo', 'workflow'
git version 2.54.0.windows.1

Subscription          SubId                                 User
sub-mfs-platform-lab  26e19954-3f0d-4866-9c6c-cc2aafc2b355  edilson.devops@outlook.com
```

**Como interpretar:**
- Azure CLI 2.x, Terraform 1.15.x, Git 2.x. Tudo certo.
- `gh` está logado como `edymonte`, com `repo` e `workflow`, que o CI precisa.
- A linha final mostra **assinatura + usuário**. É a confirmação de que você está no lugar certo.

**Pegadinhas:**
- O comando do roteiro, `az version --query '"azure-cli"'`, **falha no PowerShell** com `invalid jmespath_type value: 'azure-cli'`, porque as aspas internas se perdem. Use a versão acima (ler o JSON).
- O `-o table` **esconde campos chamados `id`**. Por isso o alias `subId:id`.
- O Terraform local é o **1.15.7**, mas o CI usa o **1.12.2**. Não impede nada, só vale saber que existe essa diferença.

**Pergunta de checagem:** *se `az account show` mostrar outra assinatura, o que você faz?* → `az account set --subscription 26e19954-3f0d-4866-9c6c-cc2aafc2b355` e confere de novo. Ambiente errado é bloqueio de ambiente, não erro técnico.

---

### Passo 2 — Inventário das camadas

```mermaid
flowchart LR
 A["Passo 2 — Inventário das camadas"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**Objetivo:** saber o que está **implantado**, e não só o que existe em código.

```powershell
./scripts/azp.ps1 status
```

**Saída que obtive:**
```
05-identity        DEPLOYED (14 resources)
10-foundation      DEPLOYED (23 resources)
20-governance      DEPLOYED (10 resources)
30-data            empty
40-aks             empty
50-edge            empty
60-observability   empty
70-datadog         empty
```

**Como interpretar:** o script lê o state remoto de cada camada. Quem tem recursos é `DEPLOYED`. A **00-bootstrap não aparece** porque usa state local.

**Pergunta de checagem:** *por que a 00-bootstrap não tem state remoto?* → porque ela cria o storage que guarda os states. É o problema do ovo e da galinha.

---

### Passo 3 — Mapa de resource groups por camada

```mermaid
flowchart LR
 A["Passo 3 — Mapa de resource groups por camada"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**Objetivo:** ligar cada resource group à camada que o criou.

```powershell
$g = az group list -o json | ConvertFrom-Json | Where-Object { $_.name -like 'rg-mfs*' -or $_.name -like 'MA_*' }
$g | ForEach-Object {
  $n = (az resource list -g $_.name -o json | ConvertFrom-Json).Count
  [pscustomobject]@{ rg=$_.name; location=$_.location; resources=$n; managedBy=$_.managedBy }
} | Format-Table -AutoSize
```

**Saída que obtive:**
```
rg                             location resources managedBy
rg-mfs-tfstate                 eastus2          1
rg-mfs-dns                     eastus2          1
rg-mfs-portal-lab              eastus2          2
rg-mfs-hub-lab                 eastus2         10
MA_amw-mfs-lab_eastus2_managed eastus2          2 /subscriptions/26e19954-…
```

**Tabela de resposta:**

| Resource group | Recursos | Camada | O que tem |
|---|---|---|---|
| `rg-mfs-tfstate` | 1 | 00-bootstrap | storage do state |
| `rg-mfs-dns` | 1 | 00-bootstrap | zona pública `edymonte.com.br` |
| `rg-mfs-hub-lab` | 10 | 10-foundation | VNet hub, zonas DNS privadas, Log Analytics, Azure Monitor workspace, action group |
| `rg-mfs-portal-lab` | 2 | 10-foundation | VNet do spoke e NSG do AKS |
| `MA_amw-mfs-lab_…_managed` | 2 | **gerenciado pelo Azure Monitor** | **não mexer** |

**Pegadinha:** `managedBy` preenchido significa que um serviço do Azure é dono daquele grupo. Você não apaga nem edita.

As camadas **05** (Entra ID) e **20** (policies na assinatura) **não têm resource group**, por isso não aparecem neste mapa.

---

### Passo 4 — Sua lista de lacunas (este passo é só seu)

```mermaid
flowchart LR
 A["Passo 4 — Sua lista de lacunas (este passo é só seu)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**Objetivo:** descobrir o que você ainda **não** sabe explicar, para o resto do sprint atacar isso primeiro.

Dê a si mesmo uma nota para cada tema:
- **0** = não consigo,
- **1** = consigo com anotações,
- **2** = explicaria para um cliente hoje, sem consultar.

Temas: VNet peering · NSG · DNS privado · RBAC (plano de dados e de controle) · state do Terraform · lock · drift · YAML do GitHub Actions · OIDC · environments e aprovações · templates do Azure DevOps · service connections.

Seja rigoroso: **2 só vale se você responderia a pergunta de entrevista agora, sem notas.** Os temas com 0 ou 1 viram exercício extra no bloco correspondente.

> Eu **não** preenchi esta lista por você. A lista de lacunas do **ambiente** que encontrei está na seção 8.

---

## 5. Perguntas de recall (estude as respostas)

1. **Quais camadas e o que cada uma faz? Quais estão implantadas?**
   00-bootstrap (state), 05-identity (OIDC e RBAC), 10-foundation (hub e spoke, NSG, DNS privado, Log Analytics), 20-governance (Policy, Defender), 30-data, 40-aks, 50-edge, 60-observability, 70-datadog. Implantadas: 00, 05, 10 e 20.
2. **Onde fica o state e como o pipeline entra no Azure sem segredo?**
   Um blob por camada no container `tfstate`, acessado por Entra ID, shared keys desativadas. O pipeline usa OIDC: o CI emite um token curto e o Entra o troca porque uma credencial federada confia naquele emissor e assunto.
3. **Job, stage e environment?**
   Job = passos num runner. Stage agrupa jobs no Azure Pipelines (o GitHub não tem stage; usa `needs`). Environment = alvo de deploy com proteção, e no GitHub muda o *subject* do OIDC.
4. **Um `terraform plan` falhou no CI. Quais as três primeiras coisas a checar?**
   (1) O passo e o erro exato. (2) A identidade: qual principal, qual subject, se tem RBAC na assinatura e no state. (3) O que mudou: commit, variáveis, versão do provider, lock deixado, drift.

---

## 6. Critérios de conclusão (o portal confere)

| Critério | Como se prova |
|---|---|
| `tools-ready` | az, terraform, gh e git instalados, gh logado (automático) |
| `azure-lab-context` | logado numa assinatura que tem `rg-mfs-tfstate` (automático) |
| `deployed-layers` | state de 05, 10 e 20 legível (automático) |
| `recall-recorded` | as 4 perguntas respondidas **antes** de ver as respostas |
| `attempts-recorded` | uma tentativa registrada por passo |
| `gap-list-reviewed` | sua lista de lacunas, revisada |
| `english-answer` | resposta em inglês de 60–90 s |
| `feedback-recorded` | notas de técnica, autonomia e inglês |

---

## 7. Explique em inglês

**Pergunta:** *"Walk me through the platform you operate: what is deployed today, how is it organised and what would you improve first?"*

**Resposta modelo:**
> "The platform has nine Terraform layers, one state file per layer, so a change to identity cannot break the network plan. Four are deployed: bootstrap, identity, foundation and governance. The state lives in a storage account that is read with Entra ID, so there are no shared keys. The heavier layers, like AKS and edge, are written but not deployed yet, to control cost. The first thing I would improve is the CI login, which is failing on pull requests."

**Perguntas de acompanhamento:** *Why one state per layer?* · *What is only code and not deployed yet, and why?*

**Vocabulário:** *deployed* (implantado) · *layer* (camada) · *state* (estado) · *drift* (desvio) · *to control cost* (para controlar custo).

---

## 8. O que encontrei neste ambiente (lacunas reais)

1. O `--query` com aspas internas quebra no PowerShell (passo 1).
2. A 00-bootstrap usa state local e **não aparece** no `status`.
3. Havia um budget criado à mão duplicando o que o Terraform já criava.
4. Existiam duas assinaturas com o mesmo nome.
5. O login OIDC do CI falha com `AADSTS700213` (assunto da sessão C003).
6. O `azp.ps1 status` cria blobs de state vazios (seção 2).

---

## 9. Como refazer sozinho (checklist)

- [ ] Abrir o R1 no portal e responder o recall **sem consultar** (vale "não lembro").
- [ ] Rodar o passo 1 e colar a saída na sua tentativa.
- [ ] Rodar o passo 2 e **prever o resultado antes**.
- [ ] Rodar o passo 3 e escrever a tabela de resposta com as suas palavras.
- [ ] Fazer a autoavaliação 0–2 (passo 4).
- [ ] Rodar o checker do portal (botão de checagem do R1).
- [ ] Gravar a resposta em inglês e o feedback.
