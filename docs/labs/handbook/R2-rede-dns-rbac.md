# R2 — Guia integrado de revisão visual e prática

> Fonte técnica: [guia original](https://github.com/edymonte/az400-reforcos/blob/main/relatorios/guia-sprint/R2-rede-dns-rbac.md), blob 40774499df8535e006853bf50cbe49451e0d7bbb. Material histórico preservado abaixo; outputs, assinatura, storage e agenda antigos não são evidência atual. Reforço já percorrido na jornada; repetir para autonomia.

## Arquitetura visual

![R2 arquitetura](assets/R2-architecture.svg)

**Como ler:** Hub VNet → Spoke VNet → Private Endpoint → Storage / serviço PaaS. As setas representam a sequência lógica de revisão, não necessariamente tráfego.

**Roteiro de inspeção:** Virtual networks → Peerings; NSG → Inbound rules; Private DNS zones → Virtual network links.

**Decisão técnica:** Private DNS: vincular VNets necessárias; RBAC não substitui rede.

O diagrama é didático; use os comandos e checkpoints abaixo para verificar o ambiente.

## Fluxo de decisões

[Mapa histórico complementar](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R2-fluxo-decisoes.png)

O fluxo local abaixo permanece disponível sem depender da imagem externa.

## Sequência de prática

```mermaid
flowchart TD
 S0["Peering nos dois sentidos"]
 S1["NSG: primeira regra aplicável"]
 S2["Private DNS e links"]
 S3["RBAC: management e data plane"]
 S4["Identidades e design review"]
 S0 --> S1
 S1 --> S2
 S2 --> S3
 S3 --> S4
```

[Guia visual completo, com arquitetura e analogias](https://github.com/edymonte/az400-reforcos/blob/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/R2-siga-o-pacote.md)

## Antes de executar — atualização de segurança

Confirme tenant, subscription e recursos atuais com comandos de leitura. Não reutilize IDs ou nomes de storage históricos sem verificar. Não execute apply, destroy, force-unlock, alterações de rede/RBAC/OIDC ou deploy pago sem aprovação explícita. Plan pode adquirir lease e alterar metadados do backend; status pode inicializar state vazio. Não exponha state, tokens ou planos. Diagramas são ilustrações, não screenshots de execução. 

## Roteiro técnico original (histórico)

# R2 — Azure: rede, NSG, DNS privado, identidade e RBAC

**Tempo:** cerca de 90 minutos · **Onde:** PowerShell · **Risco:** **somente leitura.** Nenhum comando deste bloco altera o Azure.

---

## 1. Resumo em 30 segundos

Você vai ler a rede que já está implantada **como um revisor**: provar que o peering funciona, explicar a ordem das regras do NSG, entender por que o DNS privado precisa de dois vínculos e dizer **quem pode ler o state do Terraform e por quê**.

Perguntas de entrevista que este bloco responde:
- *"Como o tráfego chega à sua carga de trabalho e como você o restringe?"*
- *"O Owner não consegue ler o blob. Por quê?"*

---

## 2. Antes de começar

| Item | Valor |
|---|---|
| Camada necessária | `10-foundation` implantada (está) |
| Ferramenta | `az` logado na `sub-mfs-platform-lab` |
| Resource groups usados | `rg-mfs-hub-lab`, `rg-mfs-portal-lab`, `rg-mfs-tfstate` |
| Recursos usados | `vnet-mfs-hub-lab`, `vnet-mfs-portal-lab`, `nsg-mfs-aks-lab`, `stmfstfstateadodd` |

---

## 3. Conceitos que você precisa entender

### 3.1 Hub e spoke

```
                 ┌──────────────────────┐
                 │  vnet-mfs-hub-lab    │   serviços compartilhados
                 │  (rg-mfs-hub-lab)    │   (DNS privado, logs)
                 └──────────┬───────────┘
        peer-hub-to-portal  │  peer-portal-to-hub
                 ┌──────────┴───────────┐
                 │ vnet-mfs-portal-lab  │   carga de trabalho
                 │ (rg-mfs-portal-lab)  │   snet-aks + snet-private-endpoints
                 └──────────────────────┘
```

O **peering** é um **par de recursos**: um em cada VNet. Os dois precisam estar `Connected`. Se um lado faltar, o outro mostra `Initiated` ou `Disconnected` e **nenhum tráfego passa**.

**Peering não é transitivo.** Se os spokes A e B se ligam ao hub, A **não** alcança B pelo hub. Para isso você precisa de peering direto, de um firewall no hub com rotas (UDR) ou de Virtual WAN.

### 3.2 NSG: a ordem das regras

Um NSG avalia as regras **da menor prioridade para a maior**. **A primeira que casa vale** e as demais são ignoradas. Se nenhuma casar, entram as regras padrão (65000 em diante).

```
100  Allow  AzureFrontDoor.Backend  80,443     ← entrada pelo Front Door
110  Allow  <seu IP>/32             80,443     ← entrada do operador
4000 Deny   Internet                80,443     ← qualquer outro IP da Internet
---- regras padrão (65000 AllowVnetInBound, 65500 DenyAllInBound)
```

### 3.3 DNS privado

Quando um pod no spoke pergunta pelo IP de `meucofre.vault.azure.net`:
1. O nome público tem um **CNAME** para `privatelink.vaultcore.azure.net`.
2. A **zona privada** com esse nome guarda o **registro A com o IP privado**.
3. A zona só responde para VNets **vinculadas** a ela. **Sem o vínculo da VNet do spoke, o pod recebe o IP público** e o endpoint privado é ignorado.

Por isso cada zona precisa de **dois vínculos**: `link-hub` e `link-portal`.

### 3.4 Plano de controle e plano de dados

| Plano | O que faz | Papéis | Exemplo |
|---|---|---|---|
| **Controle** (ARM) | Gerencia o recurso | Owner, Contributor | criar o storage, mudar uma configuração |
| **Dados** | Usa o conteúdo | Storage Blob Data Reader/Contributor | **ler um blob** |

Com as *shared keys* desativadas, **não existe caminho por chave**. Mesmo o Owner **não lê o blob** sem um papel de dados.

---

## 4. Passo a passo

### Passo 1 — Provar o peering nos dois sentidos

```mermaid
flowchart LR
 A["Passo 1 — Provar o peering nos dois sentidos"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
az network vnet peering list -g rg-mfs-hub-lab --vnet-name vnet-mfs-hub-lab --query "[].{name:name, state:peeringState, remote:remoteVirtualNetwork.id}" -o table
az network vnet peering list -g rg-mfs-portal-lab --vnet-name vnet-mfs-portal-lab --query "[].{name:name, state:peeringState}" -o table
```

**Saída que obtive:**
```
Name                State
peer-hub-to-portal  Connected     (lado hub)
peer-portal-to-hub  Connected     (lado spoke)
```

**Como interpretar:** os **dois** lados existem e estão `Connected`. `Connected` significa que o par está completo e o tráfego flui.

**Pergunta de checagem:** *o que você veria se só um lado existisse?* → `Initiated` nesse lado, e nenhum tráfego.

---

### Passo 2 — Ler o NSG na ordem de avaliação

```mermaid
flowchart LR
 A["Passo 2 — Ler o NSG na ordem de avaliação"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
az network nsg rule list -g rg-mfs-portal-lab --nsg-name nsg-mfs-aks-lab -o json | ConvertFrom-Json |
  Sort-Object priority |
  Select-Object @{n='p';e={$_.priority}}, name, access, direction,
    @{n='src';e={ if ($_.sourceAddressPrefix) { $_.sourceAddressPrefix } else { $_.sourceAddressPrefixes -join ',' } }},
    @{n='ports';e={ if ($_.destinationPortRange) { $_.destinationPortRange } else { $_.destinationPortRanges -join ',' } }} |
  Format-Table -AutoSize
```

**Saída que obtive:**
```
   p name                 access direction src                    ports
 100 Allow-FrontDoor-Http Allow  Inbound   AzureFrontDoor.Backend 80,443
 110 Allow-Operator-Http  Allow  Inbound   <seu IP>/32            80,443
4000 Deny-Internet-Http   Deny   Inbound   Internet               80,443
```

> O comando do roteiro, com `sort_by(...)` e `join(...)` direto no `--query`, **também rodou** aqui. Eu usei acima uma versão com `ConvertFrom-Json`, que não depende de como o terminal trata as aspas.

**Decida para três pedidos:**

| Pedido | Regra que casa | Resultado |
|---|---|---|
| (a) Front Door → porta 443 | **100** `Allow-FrontDoor-Http` | Permitido |
| (b) Seu IP de casa → porta 80 | **110** `Allow-Operator-Http` | Permitido |
| (c) Outro IP da Internet → porta 443 | **4000** `Deny-Internet-Http` | **Negado** |

**Pegadinha:** a regra do operador usa `sourceAddressPrefixes` (uma **lista**), então `sourceAddressPrefix` vem vazio. Por isso o `Select-Object` acima olha os dois.

---

### Passo 3 — Verificar os vínculos do DNS privado

```mermaid
flowchart LR
 A["Passo 3 — Verificar os vínculos do DNS privado"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
$zones = az network private-dns zone list -g rg-mfs-hub-lab --query "[].name" -o tsv
$zones
foreach ($z in $zones) {
  "--- $z"
  az network private-dns link vnet list -g rg-mfs-hub-lab -z $z --query "[].{link:name, state:virtualNetworkLinkState, vnet:virtualNetwork.id}" -o table
}
```

**Saída que obtive:**
```
privatelink.database.windows.net
privatelink.vaultcore.azure.net

--- privatelink.database.windows.net
link-hub     Completed   …/virtualNetworks/vnet-mfs-hub-lab
link-portal  Completed   …/virtualNetworks/vnet-mfs-portal-lab
--- privatelink.vaultcore.azure.net
link-hub     Completed   …/virtualNetworks/vnet-mfs-hub-lab
link-portal  Completed   …/virtualNetworks/vnet-mfs-portal-lab
```

**Como interpretar:** duas zonas, **quatro vínculos**, todos `Completed`. Sem o `link-portal`, um pod do AKS receberia o IP público do SQL ou do Key Vault.

---

### Passo 4 — Quem pode ler o state do Terraform?

```mermaid
flowchart LR
 A["Passo 4 — Quem pode ler o state do Terraform?"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
$saId = az storage account list -g rg-mfs-tfstate --query "[0].id" -o tsv
az role assignment list --scope $saId --query "[].{who:principalName, type:principalType, role:roleDefinitionName}" -o table
```

**Saída que obtive:**
```
Who                                    Role
<seu usuário>                          Storage Blob Data Contributor
0659eb59-0dcc-48a5-b843-2c11fdc2eabc   Storage Blob Data Contributor
```

**Como interpretar:** exatamente **duas** identidades leem e gravam o state: **você** e o service principal do **GitHub Actions** (`0659eb59…`). O seu **Owner na assinatura** é herdado e é só plano de controle: **não lê o blob**.

---

### Passo 5 — Descrever as identidades dos pipelines (passo solo)

```mermaid
flowchart LR
 A["Passo 5 — Descrever as identidades dos pipelines (passo solo)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


Primeiro tente sozinho com estas dicas: os nomes começam com `app-mfs-`; use `az ad app list`, `az role assignment list --assignee <appId> --all` e `az ad app federated-credential list --id <appId>`.

```powershell
$apps = az ad app list --display-name app-mfs- --query "[].{name:displayName, appId:appId}" -o json | ConvertFrom-Json
foreach ($a in $apps) {
  "--- $($a.name)"
  az role assignment list --assignee $a.appId --all --query "[].{role:roleDefinitionName, scope:scope}" -o table
  az ad app federated-credential list --id $a.appId --query "[].{name:name, subject:subject}" -o table
  az ad app credential list --id $a.appId --query "[].{name:displayName, type:type}" -o json
}
```

**Saída que obtive (`app-mfs-github-actions`):**

| Papel | Escopo |
|---|---|
| Contributor | assinatura |
| Security Admin | assinatura |
| Role Based Access Control Administrator | assinatura |
| Resource Policy Contributor | assinatura |
| Storage Blob Data Contributor | só a conta do state |

| Credencial federada | Subject |
|---|---|
| `github-pull-request` | `repo:edymonte/azure-enterprise-platform:pull_request` |
| `github-main-branch` | `repo:edymonte/azure-enterprise-platform:ref:refs/heads/main` |
| `github-env-lab` | `repo:edymonte/azure-enterprise-platform:environment:lab` |

`az ad app credential list` retornou **`[]`**: **não há client secret** nem certificado. Esse é o ponto do OIDC.

> **Desvio do roteiro:** o roteiro fala em duas identidades, `app-mfs-github-actions` e `app-mfs-azure-devops`. **Só a do GitHub existe neste tenant.** A do Azure DevOps ainda não foi criada (ou a camada 05 não a cria com a configuração atual).
>
> **Ponto de revisão:** o papel **Role Based Access Control Administrator** permite à identidade do pipeline dar permissões a terceiros. É um privilégio alto. Num design review, a pergunta é: *"por que o pipeline precisa disso e dá para restringir o escopo?"*

---

### Passo 6 — Armadilha de design review (só análise)

```mermaid
flowchart LR
 A["Passo 6 — Armadilha de design review (só análise)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


> Um colega liga um segundo spoke (`vnet-mfs-reporting`) ao hub e diz que ele agora chama a API do portal na porta 443. Prove ou refute com as evidências acima.

**Resposta:**
- **Refutado.** O peering **não é transitivo**: o spoke de reporting não tem caminho até o spoke do portal passando pelo hub.
- **Segunda armadilha:** se existisse peering **direto**, o endereço do reporting passaria a fazer parte da tag `VirtualNetwork`. A regra 4000 (origem `Internet`) **não casa**, e a regra padrão 65000 `AllowVnetInBound` **deixa passar**. Para impedir, crie uma regra explícita.
- **Se o requisito for real:** peering direto, ou firewall no hub com UDRs, mais uma regra de NSG para **aquela origem e porta**.

---

## 5. Perguntas de recall (estude as respostas)

1. **O peering é transitivo? Se A e B fazem peering com o hub, A alcança B? O que seria preciso?**
   Não. Cada peering é um par de recursos e o tráfego não salta pelo hub. É preciso peering direto, firewall/NVA no hub com UDRs ou Virtual WAN.
2. **Como um NSG avalia as regras e o que é uma service tag?**
   Menor prioridade primeiro, a primeira que casa vale, depois as regras padrão (65000+). Service tag é um grupo de prefixos de IP mantido pela Microsoft.
3. **Como um workload do spoke resolve o nome de um private endpoint?**
   O nome público tem um CNAME para `privatelink…`; a zona privada tem o registro A com o IP privado e precisa estar vinculada à VNet que pergunta.
4. **Owner, Contributor e Storage Blob Data Contributor: quais leem um blob com shared keys desativadas?**
   Só o papel de dados. Owner e Contributor são plano de controle e não têm caminho por chave.

---

## 6. Critérios de conclusão (o portal confere)

| Critério | Como se prova |
|---|---|
| `peering-connected` | peering `Connected` nos dois sentidos (automático) |
| `nsg-rules` | NSG com as regras 100, 110 e 4000 (automático) |
| `dns-links` | as duas zonas ligadas ao hub e ao spoke (automático) |
| `state-data-role` | seu usuário tem papel de dados no storage do state (automático) |
| `recall-recorded` | 4 respostas antes de ver as soluções |
| `attempts-recorded` | uma tentativa por passo |
| `network-explained` | explicação com as **suas** saídas: decisão do NSG, por que dois vínculos e plano de controle contra plano de dados |
| `english-answer` | 60–90 s em inglês |
| `feedback-recorded` | notas, lacunas e próximo passo |

---

## 7. Explique em inglês

**Pergunta:** *"A security reviewer asks how traffic reaches your AKS subnet and how private DNS works in your hub-and-spoke network."*

**Resposta modelo:**
> "The AKS subnet lives in a spoke network peered with the hub in both directions. Its security group allows web traffic only from the Front Door service tag at priority 100 and from our operator address at 110, and denies the Internet at 4000, so the only public entry is through Front Door and its WAF. Private endpoints resolve through private DNS zones in the hub, linked to both networks, so the spoke gets the private IP. For access, we separate control plane and data plane: even an Owner cannot read the state blob, because shared keys are disabled and only a data role can."

**Acompanhamento:** *Is peering transitive?* · *Why can't an Owner read your state blob?*

**Vocabulário:** *peering* · *service tag* · *priority* · *control plane / data plane* · *least privilege* · *to resolve*.

---

## 8. Erros comuns

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Peering `Initiated` | Falta o outro lado | Conferir os dois comandos do passo 1 |
| NSG sem a regra do operador | Seu IP mudou e o `OPERATOR_IP_RANGES` ficou velho | Atualizar a variável e aplicar a camada 10 (com OK) |
| Pod resolve IP público | Falta o `link-portal` | Conferir o passo 3 |
| `AuthorizationPermissionMismatch` ao ler blob | Falta papel de dados | Conferir o passo 4 |

---

## 9. Como refazer sozinho (checklist)

- [ ] Responder o recall **sem consultar**.
- [ ] Passo 1: rodar e dizer o que `Connected` significa.
- [ ] Passo 2: **antes** de ver a tabela, decidir as três requisições do NSG.
- [ ] Passo 3: escrever o segundo comando (`link vnet list`) sozinho.
- [ ] Passo 4: identificar cada principal (você e o GitHub).
- [ ] Passo 5: descrever as identidades sem a resposta.
- [ ] Passo 6: refutar o colega com as suas palavras.
- [ ] Rodar o checker do portal e gravar o inglês e o feedback.
