# R3 — Guia integrado de revisão visual e prática

> Fonte técnica: [guia original](https://github.com/edymonte/az400-reforcos/blob/main/relatorios/guia-sprint/R3-terraform-state.md), blob daa51e49951c6830a461807d9d817dff4a2438eb. Material histórico preservado abaixo; outputs, assinatura, storage e agenda antigos não são evidência atual. Reforço já percorrido na jornada; repetir para autonomia.

## Arquitetura visual

![R3 arquitetura](assets/R3-architecture.svg)

**Como ler:** Terraform CLI → Azure Blob → Blob versions → Azure resources. As setas representam a sequência lógica de revisão, não necessariamente tráfego.

**Roteiro de inspeção:** Storage accounts → Configuration / Data protection / Containers.

**Decisão técnica:** Fluxo de revisão, não restauração automática; state restaurado não restaura recursos.

O diagrama é didático; use os comandos e checkpoints abaixo para verificar o ambiente.

## Fluxo de decisões

[Mapa histórico complementar](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R3-fluxo-decisoes.png)

O fluxo local abaixo permanece disponível sem depender da imagem externa.

## Sequência de prática

```mermaid
flowchart TD
 S0["Storage: configuração"]
 S1["Blobs e versões"]
 S2["Lease e lock"]
 S3["Plan e drift"]
 S4["Runbook de recuperação"]
 S5["Shared Key bloqueada"]
 S0 --> S1
 S1 --> S2
 S2 --> S3
 S3 --> S4
 S4 --> S5
```

[Guia visual completo, com arquitetura e analogias](https://github.com/edymonte/az400-reforcos/blob/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/R3-ciclo-do-state.md)

## Antes de executar — atualização de segurança

Confirme tenant, subscription e recursos atuais com comandos de leitura. Não reutilize IDs ou nomes de storage históricos sem verificar. Não execute apply, destroy, force-unlock, alterações de rede/RBAC/OIDC ou deploy pago sem aprovação explícita. Plan pode adquirir lease e alterar metadados do backend; status pode inicializar state vazio. Não exponha state, tokens ou planos. Diagramas são ilustrações, não screenshots de execução. 

## Roteiro técnico original (histórico)

# R3 — Terraform: state remoto, acesso, lock, plan e drift

**Tempo:** cerca de 90 minutos · **Onde:** PowerShell, em `C:\Projects\azure-enterprise-platform`, com **dois terminais** no passo 3 · **Risco:** nenhum recurso muda. O `plan` pega um lock no state e o solta; isso grava 2 versões novas no blob (veja o passo 3).

---

## 1. Resumo em 30 segundos

O state do Terraform é o **mapa** entre o seu código e o que existe no Azure. Se ele se perde, se corrompe ou vaza, o time inteiro para. Neste bloco você prova que o state está **protegido** e **recuperável**, vê um **lock** acontecer ao vivo, lê um `plan` à procura de **drift** e escreve um **runbook de recuperação** sem executá-lo.

Pergunta de entrevista: *"Onde fica o seu state, quem lê, como é travado e como você o recupera?"*

---

## 2. Antes de começar

| Item | Valor |
|---|---|
| Camadas implantadas | 00, 05, 10 e 20 |
| Ferramentas | `az` e `terraform` |
| Storage do state | `stmfstfstateadodd`, em `rg-mfs-tfstate`, container `tfstate` |
| Seu acesso | `Storage Blob Data Contributor` (veja o R2, passo 4) |

Defina a variável que os passos usam:
```powershell
cd C:\Projects\azure-enterprise-platform
$sa = az storage account list -g rg-mfs-tfstate --query "[0].name" -o tsv
$sa      # stmfstfstateadodd
```

> O exercício opcional de **lock preso** (fechar a janela no meio de um `plan`) **só se faz com o seu OK explícito**. Não foi executado.

---

## 3. Conceitos que você precisa entender

### 3.1 O que há dentro do state e por que é sensível
O mapa de cada recurso do código para o objeto real, **todos os atributos que o Terraform leu** (IPs, nomes, às vezes chaves ou connection strings), os outputs e o número de série. **Pode conter segredo em texto puro.** Por isso: acesso restrito e auditado, sem chave compartilhada.

### 3.2 Como o lock funciona
O backend `azurerm` pega um **lease** (arrendamento) no blob do state enquanto roda. Um segundo `plan`/`apply` ao mesmo tempo falha com *"Error acquiring the state lock"* e mostra quem segura.

```
disponível ──plan começa──► leased (infinite) ──plan termina──► disponível
```

### 3.3 Duas portas para o mesmo storage
| Leitura | Passa por | Quem precisa |
|---|---|---|
| Configurações da conta (`az storage account show`) | ARM (plano de controle) | Owner basta |
| Conteúdo dos blobs (`az storage blob list`) | Plano de dados | Papel `Storage Blob Data …` |

### 3.4 Drift
Diferença entre a **realidade** e o **código**, em geral por mudança manual. Detecta-se com `terraform plan`, **nunca com `apply`**. Em CI: `plan -detailed-exitcode` agendado (0 = sem mudança, 2 = mudança).

### 3.5 Recuperação
O storage tem **versionamento** e **soft delete de 7 dias**. Se o state quebrar: copiar a última versão boa por cima do blob atual, rodar `plan` e conferir que nada inesperado muda. **Nunca edite o JSON à mão.**

---

## 4. Passo a passo

### Passo 1 — Inspecionar a conta do state (plano de controle)

```mermaid
flowchart LR
 A["Passo 1 — Inspecionar a conta do state (plano de controle)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
az storage account show -n $sa -g rg-mfs-tfstate --query "{sharedKey:allowSharedKeyAccess, publicBlob:allowBlobPublicAccess, tls:minimumTlsVersion}" -o json
az storage account blob-service-properties show -n $sa -g rg-mfs-tfstate --query "{versioning:isVersioningEnabled, softDeleteDays:deleteRetentionPolicy.days}" -o json
```

**Saída que obtive:**
```json
{ "publicBlob": false, "sharedKey": false, "tls": "TLS1_2" }
{ "softDeleteDays": 7, "versioning": true }
```

**Como interpretar:** chaves compartilhadas **desativadas**, acesso público **desativado**, TLS 1.2, versionamento **ligado**, soft delete de **7 dias**. É o conjunto que protege e permite recuperar.

---

### Passo 2 — Listar os blobs e as versões (plano de dados)

```mermaid
flowchart LR
 A["Passo 2 — Listar os blobs e as versões (plano de dados)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
az storage blob list --account-name $sa -c tfstate --auth-mode login --include v --query "[].{name:name, version:versionId, current:isCurrentVersion}" -o table
```

Para só contar as versões por blob:
```powershell
az storage blob list --account-name $sa -c tfstate --auth-mode login --include v -o json | ConvertFrom-Json |
  Group-Object name | Select-Object @{n='blob';e={$_.Name}}, @{n='versoes';e={$_.Count}} | Format-Table -AutoSize
```

**Saída que obtive (depois dos planos de hoje):**
```
blob                     versoes
05-identity.tfstate           17
10-foundation.tfstate         14
20-governance.tfstate         31
30-data.tfstate                4
40-aks.tfstate                 4
50-edge.tfstate                4
60-observability.tfstate       4
70-datadog.tfstate             4
```

**Como interpretar:**
- 05, 10 e 20 têm **muitas versões**: cada `apply` grava uma.
- **Não há blob da 00-bootstrap**: ela usa state local.
- 30 a 70 têm **4 versões cada, vazias**: foram criadas hoje pelo `terraform init` do `azp.ps1 status` (R1). Não representam recursos.

---

### Passo 3 — Ver o lock acontecer (dois terminais)

```mermaid
flowchart LR
 A["Passo 3 — Ver o lock acontecer (dois terminais)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**Terminal B (inicie primeiro):**
```powershell
cd C:\Projects\azure-enterprise-platform
$sa = 'stmfstfstateadodd'
while ($true) {
  az storage blob show --account-name $sa -c tfstate -n 10-foundation.tfstate --auth-mode login --query "{lease:properties.lease.state, duration:properties.lease.duration}" -o tsv
  Start-Sleep 2
}
```

**Terminal A:**
```powershell
cd C:\Projects\azure-enterprise-platform
./scripts/azp.ps1 plan 10-foundation
```

Quando o plano terminar, **Ctrl+C no terminal B**.

**O que observei** (loop em segundo plano, o mesmo efeito):
```
18:32:04  available   None
18:32:26  leased      infinite       ← o plan pegou o lock
18:34:51  available   None           ← o plan terminou e soltou
```
O plan levou **164 s** e terminou com:
```
No changes. Your infrastructure matches the configuration.
```

**Detalhes que valem ouro em entrevista:**
- **O plan não mudou nenhum recurso, mas gravou 2 versões novas no state** (pegar e soltar o lock escreve metadados no blob). O 10-foundation foi de **12 para 14** versões.
- O ID do lock e o dono ficam gravados nos metadados do blob.
- No CI, o job de plan do pull request roda com **`-lock=false`**: por ser só leitura, ele não disputa o lock com um `apply`.
- Um segundo `apply` durante o lease falharia com **"Error acquiring the state lock"**.

---

### Passo 4 — Ler um plan à procura de drift

```mermaid
flowchart LR
 A["Passo 4 — Ler um plan à procura de drift"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
./scripts/azp.ps1 plan 20-governance
```

Leia **apenas a linha-resumo**. Pergunte-se: *há drift? se há, em qual recurso e é esperado?*

**O que obtive (34 s):**
```
No changes. Your infrastructure matches the configuration.
```
**Sem drift.** Os avisos `Value for undeclared variable` vêm do `common.tfvars.json`, que é compartilhado por todas as camadas: **não são erro**.

**Três resultados possíveis e o que fazer:**

| Resumo | Significado | Ação |
|---|---|---|
| `No changes.` | Código = realidade | Nada |
| `Plan: X to add, Y to change…` esperado | Mudança de código pendente | Revisar e aplicar |
| `Plan:` que ninguém pediu | **Drift** | Investigar quem mudou; não aplicar às cegas |

---

### Passo 5 — Escrever o runbook de recuperação (não executar)

```mermaid
flowchart LR
 A["Passo 5 — Escrever o runbook de recuperação (não executar)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


> Cenário: `20-governance.tfstate` foi sobrescrito por um arquivo quebrado. Escreva os passos e os comandos, **incluindo como você prova que a recuperação funcionou**.

**Runbook modelo:**
```powershell
# 0) Pare qualquer apply e confirme que ninguém segura o lock.

# 1) Backup do state atual (depois de ./scripts/azp.ps1 init 20-governance)
terraform -chdir=infra/terraform/20-governance state pull > backup.tfstate

# 2) Achar a última versão boa (passo 2 mostra os versionId)
az storage blob list --account-name $sa -c tfstate --auth-mode login --include v `
  --query "[?name=='20-governance.tfstate'].{v:versionId, current:isCurrentVersion}" -o table

# 3) Promover essa versão por cima do blob atual
az storage blob copy start --account-name $sa -c tfstate -b 20-governance.tfstate --auth-mode login `
  --source-uri "https://$sa.blob.core.windows.net/tfstate/20-governance.tfstate?versionid=<versionId>"

# 4) Prova: o plan deve dar "No changes" (ou só o que você espera)
./scripts/azp.ps1 plan 20-governance
```
**Regras:** nunca edite o JSON; um `state push` de série antiga é recusado sem `-force`.

---

### Passo 6 — Break/fix: a chave que não funciona (só leitura)

```mermaid
flowchart LR
 A["Passo 6 — Break/fix: a chave que não funciona (só leitura)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**Preveja primeiro:** o que acontece se listar os blobs com **chave**?

```powershell
az storage blob list --account-name $sa -c tfstate --auth-mode key -o table
```

**O que obtive:**
```
There are no credentials provided in your command and environment, we will query for account key…
…
ErrorCode:KeyBasedAuthenticationNotPermitted
```

**Explicação:** a conta tem `allowSharedKeyAccess = false`, então autenticar por chave é **proibido**. **A correção correta é `--auth-mode login` com um papel de dados. Nunca reative as chaves.**

> **Opcional, só com seu OK:** fechar a janela do terminal no meio de um `plan` deixa um **lock preso**. A saída segura é confirmar que nada roda e usar `terraform -chdir=infra/terraform/10-foundation force-unlock <LockID>` (ou `az storage blob lease break`).

---

## 5. Perguntas de recall (estude as respostas)

1. **O que há dentro do state e por que é sensível?**
   O mapa dos recursos, todos os atributos lidos (às vezes chaves e connection strings), os outputs e o serial. Pode ter segredo em texto puro, então precisa de acesso restrito e auditado.
2. **Como o backend azurerm trava o state e o que acontece com um segundo apply?**
   Pega um lease no blob e grava a informação do lock nos metadados. O segundo apply falha com "Error acquiring the state lock" e mostra o ID e o dono.
3. **O que é drift e como detectar sem mudar nada?**
   Diferença entre a infraestrutura real e o código/state. Detecta-se com `terraform plan`, em CI com `-detailed-exitcode` agendado, nunca com `apply`.
4. **O state de uma camada corrompeu. Como recuperar?**
   Backup (`state pull`), achar a última versão boa, copiá-la sobre o blob atual, rodar `plan` e confirmar que não há mudança inesperada. Nunca editar o JSON à mão.

---

## 6. Critérios de conclusão (o portal confere)

| Critério | Como se prova |
|---|---|
| `shared-key-disabled` | chaves desativadas na conta do state (automático) |
| `versioning-enabled` | versionamento ligado (automático) |
| `layer-blobs` | blobs de 05, 10 e 20 existem (automático) |
| `multiple-versions` | algum blob com 2 ou mais versões (automático) |
| `no-stale-lock` | nenhum blob ficou com lease no fim (automático) |
| `recall-recorded` | 4 respostas antes das soluções |
| `attempts-recorded` | uma tentativa por passo |
| `plan-and-runbook-reviewed` | resumo do plan interpretado e runbook revisado |
| `english-answer` | 60–90 s em inglês |
| `feedback-recorded` | notas, lacunas e próximo passo |

Ao final de **todo** o bloco, confira que não sobrou lock:
```powershell
az storage blob list --account-name $sa -c tfstate --auth-mode login --query "[?isCurrentVersion].{name:name, lease:properties.lease.state}" -o table
```
Todos devem estar `available`. Foi o que obtive.

---

## 7. Explique em inglês

**Pergunta:** *"Where does your Terraform state live, who can read it, how is it locked and how would you recover it?"*

**Resposta modelo:**
> "Each layer has its own state blob in an Azure Storage account with shared keys and public access disabled, so the only way in is Entra ID with a Storage Blob Data role. During plan and apply, Terraform takes a lease on the blob, so a second run fails to get the lock instead of corrupting the state. Versioning and soft delete are on: if a state is corrupted, I back up the current one, promote the last good version and run a plan to confirm nothing unexpected changes. Drift is caught by a scheduled plan with detailed exit codes."

**Acompanhamento:** *Why is the bootstrap layer on local state?* · *How do you detect drift?*

**Vocabulário:** *state* · *lock / lease* · *drift* · *to promote a version* · *soft delete* · *to recover*.

---

## 8. Erros comuns

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| `KeyBasedAuthenticationNotPermitted` | Usou `--auth-mode key` | Usar `--auth-mode login` |
| `AuthorizationPermissionMismatch` | Falta papel de dados | Pedir `Storage Blob Data Contributor` |
| `Error acquiring the state lock` | Outro plan/apply rodando, ou lock preso | Confirmar que nada roda e só então `force-unlock` |
| `plan` demora muito | Muitos recursos e refresh | O 10-foundation levou 164 s; o 20-governance, 34 s |

---

## 9. Como refazer sozinho (checklist)

- [ ] Responder o recall **sem consultar**.
- [ ] Passo 1: ler as 5 configurações e dizer por que cada uma importa.
- [ ] Passo 2: dizer qual camada tem mais versões e por que não há blob da 00.
- [ ] Passo 3: abrir dois terminais e ver `available → leased → available`.
- [ ] Passo 4: ler só a linha-resumo e decidir se há drift.
- [ ] Passo 5: escrever o runbook **antes** de ver o modelo.
- [ ] Passo 6: prever o erro antes de rodar.
- [ ] Conferir que nenhum lease ficou preso, rodar o checker e gravar o inglês e o feedback.
