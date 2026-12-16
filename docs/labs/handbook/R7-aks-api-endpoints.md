# R7 — Guia integrado de revisão visual e prática

> Fonte técnica: [guia original](https://github.com/edymonte/az400-reforcos/blob/main/relatorios/guia-sprint/R7-aks-api-endpoints.md), blob 7e128e4505061bd2fdff21932c34aa60b9e4e62d. Material histórico preservado abaixo; outputs, assinatura, storage e agenda antigos não são evidência atual. Planejado: não presumir execução pessoal ou recursos ativos.

## Mapa mental

![R7 mapa mental](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R7-mapa-mental.svg)

## Fluxo de decisões

![R7 fluxo de decisões](https://raw.githubusercontent.com/edymonte/az400-reforcos/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/assets/maps/R7-fluxo-decisoes.svg)

## Sequência de prática

```mermaid
flowchart TD
 S0["API e Ingress"]
 S1["Service e endpoints"]
 S2["Pod e readiness"]
 S3["Diagnóstico HTTP 503"]
 S0 --> S1
 S1 --> S2
 S2 --> S3
```

[Guia visual completo, com arquitetura e analogias](https://github.com/edymonte/az400-reforcos/blob/2c186569d22f2a2ded994987f9089cd8c418cbcd/relatorios/guia-visual/R7-aks-apis-endpoints.md)

## Antes de executar — atualização de segurança

Confirme tenant, subscription e recursos atuais com comandos de leitura. Não reutilize IDs ou nomes de storage históricos sem verificar. Não execute apply, destroy, force-unlock, alterações de rede/RBAC/OIDC ou deploy pago sem aprovação explícita. Plan pode adquirir lease e alterar metadados do backend; status pode inicializar state vazio. Não exponha state, tokens ou planos. Diagramas são ilustrações, não screenshots de execução. 

## Roteiro técnico original (histórico)

# R7 — Kubernetes e AKS: workloads de API, endpoints e troubleshooting

> **Guia visual complementar:** [abrir R7 — mapa mental, decisões e história](../guia-visual/R7-aks-apis-endpoints.md). Comece pelos fundamentos de HTTP no [laboratório de API e endpoints](../guia-visual/R7-api-endpoints-lab.md). Leia os dois antes deste roteiro técnico.

> **English immersion — start with the story:** [Read R7 illustrated story (English)](../guia-visual/historias/R7-historia-e2e-en.md). Technical steps below remain in Portuguese.

![R7 illustrated E2E story in English](../guia-visual/assets/historias/R7-historia-e2e-en.jpg)

**Tempo:** cerca de 120 minutos · **Agenda do portal:** 19/11 · **Onde:** PowerShell e editor de texto, no repositório `C:\Projects\azure-enterprise-platform` · **Risco:** nenhum. Leitura de código e `helm lint`/`helm template` **locais**. Os comandos `kubectl` deste guia são **somente para quando houver um cluster AKS já aprovado e de pé**; hoje não há.

> **Legenda de evidência (leia antes):**
> - **[Executado em 10/11/2026]**: eu li o arquivo em `origin/main` (commit `2f0d0a0`) ou rodei o comando **localmente** e vi a saída. Nada foi executado no Azure ou num cluster.
> - **[Do arquivo]**: está escrito no código, mas não foi executado.
> - **[Cenário hipotético]**: incidente didático. Não aconteceu, e nenhum AKS foi consultado.

---

## 1. Resumo em 30 segundos

Você vai seguir **uma requisição HTTP real do Customer Portal** (`GET /api/products`) desde o navegador até o Pod, usando só os arquivos do repositório: o código da API, o chart Helm e a camada Terraform `40-aks`. Depois vai escrever um **runbook de diagnóstico** para 404, 503, `ImagePullBackOff` e `CrashLoopBackOff`, baseado em evidência, e explicar a diferença entre três "endpoints" que costumam ser confundidos.

O detalhe que muda tudo neste bloco: **a API nunca devolve 503 em `/api/products`**. Ela devolve `500`. Se o cliente recebe `503`, quem respondeu foi, muito provavelmente, a **camada de entrada** (o NGINX do Ingress) por falta de Pod pronto. Você vai provar isso lendo o código.

Pergunta de entrevista: *"A client reports GET /api/products returns HTTP 503 from AKS. Walk through the API endpoint, Ingress, Service, Pod and database checks, and explain secretless workload identity."*

---

## 2. Antes de começar

| Item | Valor |
|---|---|
| Repositório | `C:\Projects\azure-enterprise-platform` |
| API | `app/customer-portal/api/src/app.js` |
| Chart Helm | `gitops/charts/customer-portal/` → `templates/api.yaml`, `templates/platform.yaml`, `values.yaml` |
| Valores por ambiente | `gitops/envs/dev/values.yaml` e `gitops/envs/dev/platform.values.yaml` |
| Controlador de Ingress | `gitops/platform/ingress/nginx-controller.yaml` |
| AKS em Terraform | `infra/terraform/40-aks/main.tf` |
| Ferramentas | `git`, `helm` (instalado: v4.2.2), `kubectl` só se houver cluster |
| Pré-requisitos | R4, R5 e R6. Se Kubernetes estiver enferrujado, leia a seção 3.1 com calma antes de tudo |

**Atualize o clone antes de começar.** Em 10/11 o seu clone local estava em *HEAD destacado* (`22e81f4`), mais antigo que a `main` remota, onde estão os arquivos de R7/R8:

```powershell
cd C:\Projects\azure-enterprise-platform
git status -sb                 # confira se há mudança local antes de trocar de branch
git switch main
git pull --ff-only
```

> **Se não houver cluster** (o caso de hoje): todo o bloco é feito **offline**. Diga isso explicitamente no portal. Uma renderização de Helm **não** é evidência de deploy.

---

## 3. Conceitos que você precisa entender

### 3.1 Kubernetes do zero: os objetos que este chart cria

Antes de seguir uma requisição, você precisa saber **quem é quem** dentro do cluster. O `helm template` do passo 2 gera exatamente 11 objetos [Executado em 10/11/2026]. Esta seção explica cada um, mais os que não aparecem no YAML mas existem por causa deles.

**Analogia única — uma loja de rede num shopping:** o **cluster** é o shopping; o **namespace** é uma loja (dev e prod são lojas separadas); o **Deployment** é o gerente que diz "quero sempre N atendentes com este uniforme"; o **ReplicaSet** é a escala de turno de **uma** versão do uniforme; o **Pod** é o atendente; o **Service** é o balcão com um número fixo que chama qualquer atendente livre; o **HPA** é quem chama temporários quando a fila cresce. A analogia não cobre rede, identidade nem a escolha do nó onde o Pod roda.

#### A hierarquia que você precisa desenhar sem olhar

```
Cluster AKS
├── Node pools (Terraform): "system" (componentes críticos) e "apps" (opcional, label workload=application)
└── Namespaces: portal-dev, portal-prod, argocd, app-routing-system, kube-system, datadog
    └── portal-dev
        ├── HPA customer-portal-api ──ajusta réplicas──▶ Deployment customer-portal-api
        │                                                  └── ReplicaSet (um por versão do Pod; guarda 3 antigos)
        │                                                        └── Pods (container api :8080)
        ├── Service customer-portal-api ──seletor──▶ Pods prontos (EndpointSlice)
        ├── Deployment customer-portal-web ─▶ ReplicaSet ─▶ Pods  ◀── Service customer-portal-web
        ├── Ingress customer-portal (/api e /)
        ├── ServiceAccount, PodDisruptionBudget, NetworkPolicy, PodMonitor
        └── Job customer-portal-smoke (PostSync, só depois de cada sync)
```

#### Objeto por objeto

| Objeto | Problema que resolve | Neste chart [Do arquivo] | Se der errado, você vê… |
|---|---|---|---|
| **Namespace** | Separar ambientes e permissões dentro do mesmo cluster | `portal-dev` e `portal-prod`, criados pelo Argo CD (`CreateNamespace=true`). O NGINX fica em `app-routing-system`; o Argo CD em `argocd` | `kubectl get pods` "vazio" porque faltou o `-n portal-dev` |
| **Deployment** | Manter N cópias de uma versão e trocar de versão sem parar o serviço | `customer-portal-api` e `customer-portal-web`; `revisionHistoryLimit: 3`; sem `strategy` declarada, então vale o padrão **RollingUpdate** (até 25% a mais e 25% indisponível) | Rollout parado: `rollout status` não termina |
| **ReplicaSet** | Garantir o número de Pods de **uma** versão do template. Você não cria: o Deployment cria | Um RS por mudança no template (imagem, env, labels). Ficam até 3 antigos, e é isso que permite o `rollout undo` | Dois RS com Pods ao mesmo tempo = rollout em andamento ou travado |
| **Pod** | Rodar o container | `api` na porta 8080, usuário 1000 sem root, `requests 50m/96Mi`, `limits 500m/256Mi`, probes em `/healthz` e `/readyz` | `Pending` (nenhum nó com recurso), `CrashLoopBackOff`, `ImagePullBackOff`, `OOMKilled` (passou de 256Mi) |
| **HorizontalPodAutoscaler** | Ajustar réplicas conforme a carga | Alvo: Deployment da API; **CPU média de 60% do *request***; dev 1–3, prod 2–6. Com o HPA ligado, o chart **omite** `replicas` da API | `TARGETS <unknown>/60%` (sem métricas); preso no máximo enquanto a fila cresce |
| **Service** | Endereço e nome estáveis para Pods que nascem e morrem | ClusterIP `customer-portal-api:80 → 8080` e `customer-portal-web` | EndpointSlice vazio = seletor errado ou nenhum Pod pronto |
| **Ingress** | Rota HTTP de fora para dentro | `/api` e `/`, classe `portal-nginx` | 404 = host/caminho; 503 = sem upstream pronto |
| **ServiceAccount** | Identidade **do Pod** dentro do Kubernetes | `customer-portal-api`, anotada com o client-id da identidade gerenciada (workload identity, seção 3.5) | Pod sem acesso ao Key Vault por SA ou anotação errados |
| **PodDisruptionBudget** | Impedir que manutenção derrube todos os Pods de uma vez | `minAvailable: 1` para a API | Dreno de nó (upgrade) **travado** esperando o PDB |
| **NetworkPolicy** | Firewall entre Pods | Só `app-routing-system`, `kube-system`, `datadog` e o smoke Job chegam à porta 8080 | Timeout ao testar de um Pod de debug |
| **Job** | Rodar uma tarefa até terminar, não para sempre | `customer-portal-smoke`, hook **PostSync** do Argo CD, `backoffLimit: 0`, prazo de 420 s (R8) | Sync do Argo CD marcado **Failed** |
| **PodMonitor** | Dizer ao Prometheus gerenciado onde coletar métricas | `/metrics` da API a cada 30 s | Painel sem dados; a aplicação continua funcionando |

**O que este chart não usa, e por quê:** não há **ConfigMap** nem **Secret** do Kubernetes. A configuração vai como variáveis de ambiente direto no Deployment, e o segredo vem do **Key Vault** pelo CSI driver (`SecretProviderClass`), autenticado por workload identity. Também não há **StatefulSet** (a API não guarda estado no Pod) nem **DaemonSet** no chart (o agente do Datadog, quando ligado, é instalado pelo operador no namespace `datadog`).

#### Como o rollout acontece de verdade

1. O PR de deploy muda a tag no `values.yaml` → o Argo CD aplica um Deployment com template novo.
2. O Deployment cria um **ReplicaSet novo** e sobe Pods nele (até 25% acima do desejado).
3. Cada Pod novo só entra no Service quando a **readiness** (`/readyz`) passa.
4. Conforme os novos ficam prontos, o RS antigo é **reduzido** a zero. Ele não é apagado: fica guardado (até 3).
5. Se os Pods novos **nunca** ficam prontos, o rollout para no meio e os Pods antigos continuam atendendo. É assim que a readiness protege o cliente.

#### Como o HPA decide

`réplicas desejadas = arredondar para cima(réplicas atuais × uso médio de CPU ÷ alvo)`. O uso é relativo ao **request**: 60% de `50m` = `30m` por Pod. Exemplo: 2 Pods usando em média `60m` (120% do request) → 2 × 120 ÷ 60 = **4 réplicas**, limitado ao máximo do ambiente. Sem `requests` de CPU no Pod, o HPA não consegue calcular. O AKS já traz o **metrics-server**, que fornece esses números.

**HPA × autoscaler de nós:** o HPA cria **Pods**. Se não houver espaço nos nós, os Pods ficam `Pending` e o **cluster autoscaler** do node pool (`auto_scaling_enabled = true` no `40-aks`) cria **nós**. São dois níveis diferentes.

#### Pegadinha real: HPA mínimo 1 + PDB `minAvailable: 1` em dev

Em dev o HPA pode ficar com **1** réplica, e o PDB exige **1** disponível. Quando o AKS for drenar o nó num upgrade (`node_os_upgrade_channel = "NodeImage"`, `max_surge = "33%"`), ele **não pode** expulsar esse único Pod, e o dreno trava até o tempo limite. Em prod (mínimo 2) isso não acontece. Opções para discutir na revisão: mínimo 2 também em dev, ou `maxUnavailable: 1` no PDB. **Não mude agora**: é uma proposta para PR.

### 3.2 O caminho da requisição pelos objetos

| Objeto | O que faz | Neste repositório |
|---|---|---|
| **Pod** | Roda o container | Container `api`, porta `8080` (nome `http`) |
| **Deployment** | Mantém N réplicas e faz rollout | `customer-portal-api`; as réplicas vêm do **HPA** (1–3 em dev, 2–6 em prod) |
| **Service** (ClusterIP) | Endereço estável que encaminha para os Pods **prontos** que casam com o seletor | `customer-portal-api`: porta `80` → `targetPort: http` (8080) |
| **Ingress** | Regra HTTP por host/caminho, executada por um **controlador** | `/api` → `customer-portal-api`; `/` → `customer-portal-web` |

**O caminho** [Do arquivo]:

```
Navegador → (Front Door, se a camada edge existir) → NGINX gerenciado (classe portal-nginx)
  → Ingress host portal-dev.edymonte.com.br, caminho /api
  → Service customer-portal-api :80
  → Pod pronto :8080 → handler GET /api/products → banco (Azure SQL ou modo local)
```

O controlador **não** é o `ingress-nginx` da comunidade: é o **add-on de application routing do AKS** (`web_app_routing` no `40-aks`), com um recurso `NginxIngressController` chamado `portal-nginx`. Os Pods do controlador ficam no namespace `app-routing-system`.

### 3.3 Liveness × readiness × rota de negócio — leia o código

| Rota | O que o handler faz | Sucesso | Falha | Quem chama |
|---|---|---|---|---|
| `GET /healthz` | Responde `{status:"ok"}` sem tocar em nada | 200 | — | **livenessProbe** |
| `GET /readyz` | `db.ping()` | 200 | **503** `not-ready` | **readinessProbe** |
| `GET /api/info` | Serviço, versão, ambiente, Pod, modo do banco | 200 | — | Smoke (versão) |
| `GET /api/products` | `db.listProducts()` | 200 | **500** `database unavailable` | Smoke (rota de negócio) |
| `GET /metrics` | Métricas Prometheus | 200 | — | PodMonitor |

[Executado em 10/11/2026 — leitura de `app.js`, linhas 72–117.]

Duas consequências que você precisa saber explicar:

1. **Banco fora do ar → todos os Pods ficam *não prontos*.** A readiness chama `/readyz`, que pinga o banco. Três falhas seguidas (`failureThreshold: 3`, a cada 10 s) tiram o Pod do Service. A liveness (`/healthz`) continua 200, então o **Pod não reinicia**: fica `Running`, mas `0/1 Ready`.
2. **Sem Pod pronto, o Service fica sem endpoints, e o NGINX responde 503** para tudo que está em `/api`, inclusive `/api/info`. Por isso "503 em `/api/products`" aponta primeiro para **readiness/endpoints**, não para o código da rota.

Existe ainda um **middleware de chaos** em `/api` que, se `chaos.errorRate` > 0 no `values.yaml`, devolve **500** `injected failure (chaos)`. Ele não afeta `/healthz`, `/readyz` nem `/metrics`. Em dev e prod está `"0"` [Do arquivo].

### 3.4 Três "endpoints" que não são a mesma coisa

| Endpoint | Quem usa | Caminho de rede | Identidade/autorização | Primeiro teste em 401 / 403 / timeout |
|---|---|---|---|---|
| **HTTP da aplicação** (`GET /api/products`) | Usuário, smoke | Edge → Ingress → Service → Pod | Da aplicação (hoje a API não exige autenticação) | Quem respondeu? Ingress ou app? |
| **API server do Kubernetes** | `kubectl`, Argo CD, controladores | Plano de controle do AKS, restrito por `authorized_ip_ranges` quando definidos | **Entra ID + Azure RBAC** (`local_account_disabled = true`, `azure_rbac_enabled = true`) | 401: login/token (`kubelogin`); 403: papel RBAC no escopo; timeout: seu IP fora da lista |
| **Azure Private Endpoint** | A API falando com Key Vault / SQL | NIC com IP privado na VNet + zona DNS privada | Do serviço Azure (ex.: `Key Vault Secrets User`) | Timeout: DNS resolvendo IP público (lembre do R2); 403: papel de dados |

[Do arquivo: `40-aks/main.tf`, linhas 55–90.]

### 3.5 Identidade da aplicação sem segredo (workload identity)

[Do arquivo] O Terraform cria a identidade gerenciada `id-…-api` e **uma credencial federada por namespace** com:

- **issuer**: a URL OIDC **do próprio cluster** (`oidc_issuer_url`);
- **subject**: `system:serviceaccount:<namespace>:customer-portal-api`;
- **audience**: `api://AzureADTokenExchange`.

O chart anota a ServiceAccount com `azure.workload.identity/client-id` e marca o Pod com `azure.workload.identity/use: "true"`. O Pod troca o token da ServiceAccount por um token do Entra e lê o Key Vault pelo **CSI driver** (`SecretProviderClass customer-portal-kv`). O acesso só funciona porque existe também o papel **`Key Vault Secrets User`** para a identidade.

**Compare com o R4:** no GitHub Actions o *issuer* é `token.actions.githubusercontent.com` e o *subject* é `repo:…:environment:lab`. Mesmo mecanismo (OIDC federado), emissores e subjects diferentes.

### 3.6 Quem é dono de quê

| Camada | Dono | Exemplos |
|---|---|---|
| Azure | **Terraform** (`40-aks`) | AKS, node pools, ACR, `AcrPull` para a identidade do kubelet, identidade da API, credenciais federadas, IP do ingress |
| Kubernetes | **GitOps** (Argo CD + Helm) | Deployment, Service, Ingress, NetworkPolicy, HPA, PDB, smoke Job |

Se você "conserta" com `kubectl edit` algo que pertence ao GitOps, o Argo CD desfaz (R8).

### 3.7 Arquitetura do cluster e responsabilidade do AKS

Até aqui você olhou **o que roda** no cluster. Em reunião, a pergunta costuma ser outra: **como o cluster funciona, quem cuida de cada parte e onde o lab difere de produção.** Esta seção responde isso. O que é Prioridade 2 (scheduling, multi-tenancy, CRDs, políticas) está no [complemento de arquitetura](R7-extra-arquitetura-plataforma.md).

**Mesma analogia, um nível acima:** se o namespace é a loja, o **control plane** é a **administração do shopping** (cadastro, regras, distribuição de espaço) e os **nós** são os **prédios** onde as lojas funcionam. No AKS, a Microsoft é dona da administração; você é responsável pelos prédios e pelo que acontece dentro deles.

#### 3.7.1 Control plane × nós

```
┌──────────────── Control plane (gerenciado pela Microsoft no AKS) ────────────────┐
│  kube-apiserver  ◀── kubectl, Argo CD, controllers, kubelets (tudo passa por ele)  │
│  etcd            ── banco chave-valor com o estado do cluster (desejado e atual)   │
│  kube-scheduler  ── escolhe em qual nó cada Pod novo vai rodar                     │
│  kube-controller-manager ── controllers: Deployment, ReplicaSet, Job, endpoints…  │
│  cloud-controller-manager ── fala com o Azure (load balancer, IP público, discos) │
└──────────────────────────────────────▲─────────────────────────────────────────────┘
                                       │ HTTPS (API server endpoint, seção 3.4)
┌────────── Nós (VMs na sua assinatura, node pools "system" e "apps") ──────────────┐
│  kubelet           ── recebe os Pods do nó, roda as probes, reporta o status      │
│  containerd        ── runtime que baixa a imagem e executa o container            │
│  Cilium (CNI)      ── IP do Pod, NetworkPolicy e balanceamento de Service (eBPF,  │
│                       substitui o kube-proxy)                                     │
│  Add-ons em Pods   ── CoreDNS, metrics-server, NGINX gerenciado, CSI, agentes     │
└────────────────────────────────────────────────────────────────────────────────────┘
```

**Viagem de um deploy, peça por peça:**
1. O Argo CD envia o Deployment novo ao **API server**, que autentica (Entra), autoriza (Azure RBAC) e grava no **etcd**.
2. O **controller de Deployment** percebe a diferença e cria um ReplicaSet; o **controller de ReplicaSet** cria Pods "sem nó".
3. O **scheduler** escolhe um nó para cada Pod, olhando `requests`, taints e regras de espalhamento.
4. O **kubelet** daquele nó vê o Pod, pede ao **containerd** a imagem do ACR (identidade do kubelet + `AcrPull`), sobe o container e começa as **probes**.
5. Quando a readiness passa, o Pod entra no **EndpointSlice**, e o **Cilium** passa a mandar tráfego do Service para ele.

Erros por etapa: `403` no passo 1 é RBAC; Pod `Pending` no 3 é falta de recurso ou taint; `ImagePullBackOff` no 4 é tag, `AcrPull` ou rede; `0/1 Ready` no 5 é readiness.

#### 3.7.2 O princípio que liga tudo: reconciliação

Cada controller faz o mesmo laço, para sempre: **ler o estado desejado → observar o estado atual → agir para aproximar os dois.** O controller de ReplicaSet recria um Pod apagado; o HPA muda réplicas; o cluster autoscaler cria nós; o **Argo CD aplica o mesmo laço ao Git**. Quem entende isso explica de uma vez por que `kubectl edit` "não pega" (R8) e por que o Kubernetes é declarativo.

#### 3.7.3 Quem é responsável pelo quê no AKS

| Parte | Microsoft | Você (plataforma) |
|---|---|---|
| API server, etcd, scheduler, controllers | Opera, faz backup do etcd, escala | Escolhe o **tier** (SLA) e quem acessa |
| Versão do Kubernetes | Publica versões e patches | **Decide e executa** o upgrade a tempo |
| Nós (VMs) | Fornece a imagem do nó atualizada | Tamanho, quantidade, upgrade da imagem, zonas, custo |
| Rede | Integra com VNet e load balancer | CIDRs, saída de tráfego, NetworkPolicy, DNS, ingress |
| Identidade e acesso | Integra com Entra | Papéis, workload identity, quem é admin |
| Workloads | — | Tudo: imagens, probes, recursos, segredos, observabilidade |

[Do arquivo] `sku_tier = "Free"` no lab: **sem SLA financeiro** para o API server. Para produção, o próprio `variables.tf` indica `Standard`, que tem SLA de uptime (maior quando o cluster usa zonas).

#### 3.7.4 Upgrades: a responsabilidade mais esquecida

- O AKS dá suporte às **três versões menores mais recentes** (N-2). Cluster que fica para trás sai do suporte e o upgrade vira um projeto.
- Ordem: **control plane primeiro, depois os node pools**, uma versão menor por vez. Antes, verificar APIs depreciadas nos manifests.
- O upgrade de nó cria um nó extra (`max_surge = "33%"`), **drena** o antigo respeitando o **PDB** e o remove. Por isso o PDB mal dimensionado trava o upgrade (seção 3.1).
- [Do arquivo] `automatic_upgrade_channel = "patch"` (patches automáticos da versão atual) e `node_os_upgrade_channel = "NodeImage"` (imagem do nó atualizada). Upgrades **de versão menor** continuam sendo decisão sua.

#### 3.7.5 Rede do cluster em quatro perguntas

| Pergunta | Resposta neste cluster [Do arquivo] |
|---|---|
| De onde vem o IP do Pod? | **Azure CNI overlay**: `pod_cidr 192.168.0.0/16`, um espaço **fora** da VNet. O nó tem IP da `snet-aks`; o Pod não consome IP da subnet |
| E o IP do Service? | `service_cidr 172.16.0.0/16`, virtual, só existe dentro do cluster. Não pode colidir com a VNet nem com redes conectadas |
| Como um Pod acha outro pelo nome? | **CoreDNS** em `172.16.0.10`: `customer-portal-api.portal-dev.svc.cluster.local` → IP do Service |
| Por onde o tráfego **sai** para a internet? | `outbound_type = "loadBalancer"`: pelo IP público do load balancer do AKS. **Não há Azure Firewall no hub nem route table** neste projeto, então a saída não é inspecionada |

Por que isso importa em reunião: **CIDRs e o modo de saída são difíceis de mudar depois**, e são as duas primeiras perguntas de quem cuida da rede corporativa (lembre do hub-spoke do R2).

#### 3.7.6 Acesso ao API server

| Opção | Como funciona | Neste cluster |
|---|---|---|
| Público com **IPs autorizados** | API na internet, só aceita os IPs da lista | Usado se `operator_ip_ranges` estiver preenchido |
| **Cluster privado** | API só com IP privado na VNet; precisa de rede (VPN, jump box, runner na VNet) | Não usado |
| Autenticação | Entra ID; contas locais desligadas | `local_account_disabled = true` |
| Autorização | **Azure RBAC para Kubernetes** (papéis do Azure) ou RBAC nativo (`Role`/`RoleBinding`) | Azure RBAC (`azure_rbac_enabled = true`) |

O Argo CD roda **dentro** do cluster, então um cluster privado não atrapalha o GitOps. Atrapalha quem precisa de `kubectl` de fora, como o CI e as pessoas.

#### 3.7.7 Alta disponibilidade: o que protege contra o quê

| Falha | Proteção | Neste cluster |
|---|---|---|
| Um Pod morre | ReplicaSet recria; várias réplicas | Sim (HPA ≥ 1 em dev, ≥ 2 em prod) |
| Um nó cai ou é drenado | Réplicas em nós diferentes + PDB | `topologySpread` por **nó** (`ScheduleAnyway`) + PDB |
| Uma **zona** do Azure cai | Node pools em **zonas de disponibilidade** + espalhamento por `topology.kubernetes.io/zone` | **Não**: nenhum node pool declara `zones` |
| A **região** cai | Segundo cluster + recriação por Terraform e GitOps | Não (fora do escopo do lab) |

#### 3.7.8 Lab × produção — o quadro para entrevista

| Tema | Lab (hoje, no código) | Produção (o que eu proporia) |
|---|---|---|
| Tier | `Free`, sem SLA | `Standard` com SLA |
| Zonas | Nenhuma | Node pools em 3 zonas, Pods espalhados por zona |
| Node pools | Só `system` (`enable_user_pool = false`) | `system` com taint `CriticalAddonsOnly` + pool `apps` |
| Saída de tráfego | IP público do load balancer, sem inspeção | Route table para Azure Firewall no hub (ou NAT gateway, se só precisar de IP fixo) |
| API server | Público, com IPs autorizados opcionais | Privado, ou IPs autorizados obrigatórios |
| Upgrade | Patch automático | Patch automático + janela de manutenção + upgrade de versão menor planejado |
| PDB × HPA | Dev pode travar dreno (mín. 1) | Mínimo 2 ou `maxUnavailable: 1` |
| Backup/DR | Git + Terraform | Mais AKS Backup/Velero se houver dado no cluster, e runbook de recriação testado |

**Nada disso deve ser mudado agora.** É material para explicar decisões e propor PRs depois, com custo avaliado: zonas, tier Standard e firewall custam dinheiro, e o crédito do Azure vence em 13/11.

---

## 4. Passo a passo

Os IDs dos passos são os mesmos do portal.

### Passo 1 — `inventory-api`: inventariar os endpoints reais (guiado)

```mermaid
flowchart LR
 A["Passo 1 — `inventory-api`: inventariar os endpoints reais (guiado)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
cd C:\Projects\azure-enterprise-platform
Select-String -Path app/customer-portal/api/src/app.js -Pattern "app\.get|app\.use\('/api'|status\(5"
```

(Se tiver o `rg`, o comando do portal funciona igual: `rg -n "app.get|/healthz|/readyz|/api/" app/customer-portal/api/src/app.js`.)

**Antes de abrir o resultado, preveja:** qual rota devolve 503? Qual devolve 500? Qual delas a readiness chama?

**Saída esperada** [Executado em 10/11/2026, leitura do arquivo]:
```
72:  app.use('/api', async (req, res, next) => {        ← middleware de chaos
77:      return res.status(500).json({ error: 'injected failure (chaos)' });
82:  app.get('/healthz', ...
84:  app.get('/readyz', ...
90:      res.status(503).json({ status: 'not-ready', error: err.message });
94:  app.get('/api/info', ...
105: app.get('/api/products', ...
110:     res.status(500).json({ error: 'database unavailable' });
114: app.get('/metrics', ...
```

Preencha a tabela da seção 3.3 **com as suas palavras**, incluindo a coluna "qual probe ou smoke deveria chamar".

**Pista se travar:** o nome da rota não basta. Leia o corpo de cada handler: quem chama `db.ping` e quem chama `db.listProducts`?

---

### Passo 2 — `trace-ingress`: Ingress → Service → Pod e renderizar o Helm (parcial)

```mermaid
flowchart LR
 A["Passo 2 — `trace-ingress`: Ingress → Service → Pod e renderizar o Helm (parcial)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**2a. Ler o roteamento:**

```powershell
Get-Content gitops/charts/customer-portal/templates/platform.yaml -TotalCount 30
Select-String -Path gitops/charts/customer-portal/templates/api.yaml -Pattern "kind:|name: customer-portal-api|app.kubernetes.io/name|containerPort|port:|targetPort|path: /"
```

Desenhe no papel: **host + caminho → Service (nome e porta) → seletor → label do Pod → porta do container**. Só depois confira:

[Do arquivo]
- Ingress `customer-portal`, `ingressClassName: portal-nginx`, host vindo de `ingress.host`;
- `/api` (Prefix) → Service **`customer-portal-api`**, porta `http`; `/` → **`customer-portal-web`**;
- Service `customer-portal-api`: `selector app.kubernetes.io/name: customer-portal-api`, porta `80` → `targetPort: http`;
- Deployment: Pod com a mesma label, `containerPort: 8080` com nome `http`;
- readiness em `/readyz` (10 s, timeout 5 s, 3 falhas); liveness em `/healthz` (início em 10 s, a cada 15 s).

**2b. Renderizar offline:**

```powershell
helm lint gitops/charts/customer-portal -f gitops/envs/dev/platform.values.yaml -f gitops/envs/dev/values.yaml
helm template portal-dev gitops/charts/customer-portal -n portal-dev `
  -f gitops/envs/dev/platform.values.yaml -f gitops/envs/dev/values.yaml > $env:TEMP\portal-dev.yaml
Select-String -Path $env:TEMP\portal-dev.yaml -Pattern "^kind:|image: |host: |ingressClassName|hook:"
```

**Saída que obtive** [Executado em 10/11/2026, helm v4.2.2, sem cluster]:
```
1 chart(s) linted, 0 chart(s) failed        (só um INFO: "icon is recommended")

11 objetos: ServiceAccount, Service ×2, Deployment ×2, HorizontalPodAutoscaler, Ingress,
           Job (PostSync), NetworkPolicy, PodDisruptionBudget, PodMonitor
image: "customer-portal-api:bootstrap"
image: "customer-portal-web:bootstrap"
image: "curlimages/curl:8.11.1"
ingressClassName: portal-nginx
host: "portal-dev.edymonte.com.br"
argocd.argoproj.io/hook: PostSync
```

**Interprete antes de seguir:**
- A imagem saiu **sem registry** (`customer-portal-api:bootstrap`). O `platform.values.yaml` está vazio porque ele é **gerado** pelo `scripts/render-gitops-values.ps1` a partir dos outputs do Terraform `40-aks`, que nunca rodou. Num cluster real, isso viraria `ErrImagePull` (o kubelet tentaria o Docker Hub).
- A tag `bootstrap` mostra que o `app.yml` **nunca abriu um PR de deploy** ainda.
- O Deployment da API **não tem `replicas`** no YAML, porque o HPA está ligado. O `replicas: 2` que aparece é do **web**.

**O que a renderização NÃO prova:** que o controlador NGINX existe, que os Pods ficariam prontos, que o DNS aponta para o ingress ou que a rota responde. É evidência **estática**.


**2c. Inventariar os objetos e a hierarquia (offline):**

```powershell
Select-String -Path $env:TEMP\portal-dev.yaml -Pattern "^kind:|^  name:|minReplicas|maxReplicas|averageUtilization|minAvailable|revisionHistoryLimit|cpu:|memory:"
```

Para cada um dos 11 objetos, escreva **uma linha**: que problema resolve e o que você veria se falhasse. Use a tabela da seção 3.1 só para conferir. Depois responda:
1. Quantos ReplicaSets existirão depois de vários deploys? E quantos Pods, com o HPA em 2 réplicas?
2. A CPU média da API está em `45m`, com 2 Pods em dev. Quantas réplicas o HPA vai pedir?
3. Por que o upgrade de nó em dev pode travar, e em prod não?

<details><summary>Referência</summary>

1. Até **4 ReplicaSets** (o atual mais 3 guardados por `revisionHistoryLimit: 3`); só o atual tem Pods: **2**.
2. `45m` ÷ `50m` = 90% do request. 2 × 90 ÷ 60 = 3 → **3 réplicas** (o máximo de dev).
3. HPA mínimo 1 + PDB `minAvailable: 1`: o único Pod não pode ser expulso. Em prod o mínimo é 2.

</details>

**Com cluster autorizado** (hoje **não** rode), os mesmos objetos ao vivo:

```powershell
kubectl get namespaces
kubectl -n portal-dev get deploy,rs,pods,svc,hpa,pdb,networkpolicy,job -o wide
kubectl -n portal-dev describe hpa customer-portal-api        # métricas atuais e eventos de escala
kubectl -n portal-dev rollout status deploy/customer-portal-api
kubectl -n portal-dev rollout history deploy/customer-portal-api
kubectl top pods -n portal-dev                                 # CPU/memória reais (metrics-server)
```

---

### Passo 3 — `aks-boundaries`: AKS, ACR, rede e workload identity (parcial)

```mermaid
flowchart LR
 A["Passo 3 — `aks-boundaries`: AKS, ACR, rede e workload identity (parcial)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


```powershell
Select-String -Path infra/terraform/40-aks/main.tf -Pattern 'resource "|oidc_issuer|workload_identity|local_account|azure_rbac|authorized_ip|network_policy|web_app_routing|AcrPull|subject|Secrets User'
```

**Não rode `terraform plan` nem `apply` aqui.** Leitura do código é suficiente.

Responda em três linhas cada, antes de conferir:
1. Qual identidade puxa a imagem do ACR, e com qual papel?
2. Qual identidade a **aplicação** usa para o Key Vault, e como o Azure sabe que o token veio do Pod certo?
3. Como uma pessoa fala com o API server, se as contas locais estão desligadas?

**Resposta de referência** [Do arquivo]:
1. A **identidade do kubelet** (`kubelet_identity[0].object_id`) com **`AcrPull`** no ACR. Não é a identidade da aplicação.
2. A identidade gerenciada **`id-…-api`**, via credencial federada com `issuer = oidc_issuer_url` do AKS e `subject = system:serviceaccount:<ns>:customer-portal-api`, mais o papel `Key Vault Secrets User`.
3. Por **Entra ID + Azure RBAC para Kubernetes** (`local_account_disabled = true`, `azure_rbac_enabled = true`), com os papéis `Azure Kubernetes Service RBAC Cluster Admin` / `Cluster User Role` atribuídos no próprio Terraform. Se houver `operator_ip_ranges`, o API server só aceita esses IPs.

Também vale notar: rede **Azure CNI overlay** com **Cilium** (dataplane e network policy), `pod_cidr 192.168.0.0/16`, `service_cidr 172.16.0.0/16`.

---

### Passo 4 — `diagnostic-runbook`: runbook de 404/503 e falhas de Pod (solo)

```mermaid
flowchart LR
 A["Passo 4 — `diagnostic-runbook`: runbook de 404/503 e falhas de Pod (solo)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


**Cenário** [Cenário hipotético]: `GET /api/products` retorna **503** pelo endereço público, mas `/healthz` responde 200 quando testado direto no IP do Pod.

Escreva, num arquivo seu, **uma linha por camada**, no formato **Observação → Hipótese → Teste somente leitura → Evidência que confirma**. Camadas: DNS/edge, Ingress e controlador, Service e EndpointSlices, Pods prontos, aplicação, banco. Inclua os ramos de `ImagePullBackOff` e `CrashLoopBackOff`.

**Comandos de leitura** (só com cluster autorizado e de pé; hoje **não** rode):

```powershell
kubectl -n portal-dev get ingress,svc,endpointslices,pods -o wide
kubectl -n portal-dev get endpointslices -l kubernetes.io/service-name=customer-portal-api -o yaml
kubectl -n portal-dev describe pod <pod-name>
kubectl -n portal-dev logs <pod-name>
kubectl -n portal-dev logs <pod-name> --previous
kubectl -n portal-dev get events --sort-by=.lastTimestamp
```

> O portal sugere `get … endpoints`. Funciona, mas o objeto `Endpoints` está **depreciado** nas versões novas do Kubernetes. Prefira **`endpointslices`**.

**Pistas:**
- Lembre da seção 3.3: a API **não gera 503** em `/api/products`. Então, quem gerou?
- `/healthz` 200 + Pod `0/1 Ready` = liveness OK, readiness falhando. O que a readiness consulta?

<details><summary>Referência — abrir só depois de escrever o seu</summary>

| Camada | Hipótese | Teste somente leitura | Evidência |
|---|---|---|---|
| Resposta | Quem gerou o 503? | Corpo e headers da resposta | Página/HTML do NGINX ≠ JSON da API |
| Pods | Nenhum Pod pronto | `get pods` | `Running` com `0/1` em READY |
| Readiness | `/readyz` falhando | `describe pod` → Events | `Readiness probe failed: HTTP probe failed with statuscode: 503` |
| Banco | `db.ping()` falha | `logs` | `readiness failed` com a mensagem do erro |
| Service | Sem backend pronto | `get endpointslices -l …` | Endereços com `ready: false` ou lista vazia |
| Seletor | Labels não casam (após mudança no chart) | Comparar `selector` × labels do Pod | Endpoints vazios mesmo com Pods prontos |
| Ingress | Host/caminho errado (isso daria **404**, não 503) | `get ingress` | Host diferente do usado pelo cliente |
| DNS/edge | Nome apontando para outro lugar | `Resolve-DnsName`, Front Door | IP ≠ IP público do ingress |
| `ImagePullBackOff` | Tag inexistente, falta de `AcrPull`, rede | `describe pod` → Events | `manifest unknown` / `unauthorized` / `i/o timeout` |
| `CrashLoopBackOff` | Erro de inicialização, configuração | `logs --previous` | Stack trace ou variável ausente; `Exit Code` em Last State |

**Primeira hipótese para o cenário:** banco inacessível → `/readyz` 503 → nenhum Pod pronto → Service sem endpoints → NGINX responde 503. **Não** mexa na probe para "fazer passar": isso mandaria tráfego para Pods que não conseguem atender.

**Armadilha de teste:** um Pod de debug qualquer em `portal-dev` **não consegue** chamar a API, porque a **NetworkPolicy** só libera a porta 8080 para os namespaces `app-routing-system`, `kube-system` e `datadog` e para Pods com `component: smoke-test`. Um timeout aí não é falha da API.

</details>

---

### Passo 5 — `endpoint-security`: explicar os três endpoints (solo)

```mermaid
flowchart LR
 A["Passo 5 — `endpoint-security`: explicar os três endpoints (solo)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


Sem consultar a seção 3.4, explique para um cliente **não técnico**, em até cinco frases, a diferença entre `GET /api/products`, o API server do AKS e um Private Endpoint do Key Vault. Para cada um, diga **o primeiro teste** que faria em caso de 401, 403 e timeout.

Não há gabarito único. A revisão confere se você **não misturou** rota HTTP com Private Link e se separou autenticação (401) de autorização (403) de rede (timeout).

---

### Passo 6 — `breakfix-pull`: `ErrImagePull` no papel (break/fix opcional)

```mermaid
flowchart LR
 A["Passo 6 — `breakfix-pull`: `ErrImagePull` no papel (break/fix opcional)"] --> B["Executar somente o passo autorizado"] --> C{"Evidência esperada?"}
 C -->|Sim| D["Registrar e avançar"]
 C -->|Não| E["Parar e diagnosticar"]
```


[Cenário hipotético] Três eventos possíveis no `describe pod`. Para cada um, dê a causa provável e a evidência que confirmaria:

```
A) Failed to pull image "acrmfslab.azurecr.io/customer-portal-api:3f9c1e2": ... manifest unknown
B) Failed to pull image "acrmfslab.azurecr.io/customer-portal-api:3f9c1e2": ... 401 Unauthorized
C) Failed to pull image "customer-portal-api:bootstrap": ... pull access denied, repository does not exist
```

<details><summary>Referência</summary>

- **A:** a tag não existe no ACR (push falhou ou tag errada no `values.yaml`). Evidência: `az acr repository show-tags` e o run do `app.yml`.
- **B:** a identidade do kubelet não tem `AcrPull` (ou o ACR é outro). Evidência: atribuição de papel no ACR.
- **C:** é o caso **real** do render de hoje: registry vazio no `platform.values.yaml`, então o kubelet procurou no Docker Hub. Evidência: o `image:` renderizado. Correção: regenerar o arquivo com `scripts/render-gitops-values.ps1` depois do `40-aks`, por PR.

Nenhum dos três se corrige com `kubectl edit`: a correção vai para o Git (R8).

</details>

---

## 5. Perguntas de recall (estude as respostas)

1. **Diferencie Pod, Deployment, Service e Ingress e trace `GET /api/products` até um Pod.**
   Pod roda o container; Deployment mantém réplicas e rollouts; o Service ClusterIP dá um endereço estável para os Pods **prontos** do seletor; o Ingress roteia host/caminho HTTP através de um controlador. Aqui: Front Door (se existir) → NGINX gerenciado `portal-nginx` → Ingress `/api` → Service `customer-portal-api:80` → Pod `:8080` → handler.
2. **API, endpoint HTTP, API server do Kubernetes e Private Endpoint são intercambiáveis?**
   Não. API é o contrato; `GET /api/products` é uma operação; o API server gerencia o cluster com Entra + RBAC; o Private Endpoint é uma NIC privada para um serviço Azure, que ainda exige autorização no serviço.
3. **`/healthz` 200 prova que a API de negócio funciona? E se a readiness retornar 503?**
   Não. `/healthz` não toca no banco. `/readyz` 503 tira o Pod dos endpoints do Service **sem reiniciá-lo**; `/api/products` pode falhar com 500 por causa do banco.
4. **Como um Pod lê o Key Vault sem segredo, e no que isso difere do OIDC do GitHub Actions?**
   Token da ServiceAccount emitido pelo issuer OIDC do AKS; credencial federada com subject `system:serviceaccount:<ns>:customer-portal-api` numa identidade gerenciada; troca por token do Entra; papel `Key Vault Secrets User`. No GitHub, o issuer é o do GitHub e o subject é repositório/environment.

5. **(Extra, fora do portal) Explique Namespace → Deployment → ReplicaSet → Pod e o papel do HPA e do PDB.**
   O namespace separa ambientes; o Deployment declara a versão e o número de cópias; ele cria um ReplicaSet por versão do template, e o ReplicaSet mantém os Pods. O HPA muda o número de réplicas pela CPU relativa ao request (60% aqui). O PDB limita quantos Pods podem sair numa manutenção (`minAvailable: 1`).
6. **(Extra) O que acontece, componente por componente, entre o Argo CD aplicar um Deployment e o Pod receber tráfego?**
   API server (autentica, autoriza, grava no etcd) → controllers de Deployment e ReplicaSet criam o Pod → scheduler escolhe o nó → kubelet + containerd baixam a imagem e sobem o container → readiness passa → EndpointSlice → Cilium encaminha o tráfego do Service.
7. **(Extra) No AKS, o que é da Microsoft e o que é seu? Cite três diferenças entre este lab e uma produção.**
   Microsoft: control plane e etcd. Você: versões e upgrades, nós, rede, identidade, workloads e custo. Diferenças: tier Free sem SLA × Standard; sem zonas × três zonas; saída pelo load balancer sem inspeção × firewall no hub (também valem API pública × privada e pool único × `system` + `apps`).

---

## 6. Critérios de conclusão (o portal confere)

| Critério | Como se prova |
|---|---|
| `recall-recorded` | 4 respostas antes das soluções |
| `attempts-recorded` | uma tentativa por passo obrigatório |
| `api-routing-reviewed` | tabela de endpoints + traço rota → Ingress → Service → Pod + resumo do `helm template`. **Saída estática não conta como deploy** |
| `aks-runbook-reviewed` | fronteiras de identidade/endpoint e runbook 404/503/Pod. **Sem AKS, declare "análise offline"** |
| `english-answer` | 60–90 s em inglês |
| `feedback-recorded` | notas, lacunas e próximo passo |

Não há checker automático neste bloco: a prova é a revisão.

---

## 7. Explique em inglês

**Pergunta:** *"A client reports GET /api/products returns HTTP 503 from AKS. Walk through the API endpoint, Ingress, Service, Pod and database checks, and explain secretless workload identity."*

**Resposta modelo:**
> "First I confirm the URL, the host, the path and who produced the 503. In our API, the products route returns 500 on a database error, so a 503 usually comes from the ingress when the Service has no ready endpoints. I trace the request from the Ingress to the API Service and its EndpointSlices, then check the Pods: they can be Running but not Ready, because the readiness probe calls /readyz, which pings the database. Events and logs tell me why. I do not change the probe or restart Pods before I have that evidence. For access to Key Vault, the Pod uses a Kubernetes ServiceAccount federated with a managed identity, so there is no stored secret, and the identity still needs an RBAC role on the vault."

**Acompanhamento:** *How does an Azure Private Endpoint differ from a REST API endpoint?* · *Would /healthz returning 200 prove the business API works?* · *What would you inspect first for ImagePullBackOff?*

**Frases de reunião (arquitetura, seção 3.7):**
> - *"AKS manages the control plane and etcd; we own versions and upgrades, nodes, networking, identity, workloads and cost."*
> - *"Everything in Kubernetes is a reconciliation loop; Argo CD extends that loop to Git."*
> - *"Pod and service CIDRs and the egress type are hard to change later, so we agree them with the network team first."*
> - *"The lab runs on the Free tier without availability zones and with unfiltered egress; for production I'd propose the Standard tier, zone-redundant node pools and egress through the hub firewall."*

**Vocabulário:** *control plane* · *etcd* · *kubelet* · *reconciliation loop* · *egress* · *availability zone* · *namespace* · *ReplicaSet* · *rolling update* · *HorizontalPodAutoscaler* · *PodDisruptionBudget* · *readiness probe* · *EndpointSlice* · *ingress controller* · *upstream* · *workload identity* · *federated credential*.

---

## 8. Pegadinhas (o que a leitura dos arquivos revelou)

| Ponto | O que o código mostra | Como falar em entrevista |
|---|---|---|
| 503 na rota de negócio | `/api/products` retorna **500**, não 503. 503 só vem do `/readyz` ou da camada de entrada | "I first check who generated the status code" |
| Controlador de Ingress | É o **add-on de application routing** (`web_app_routing`) com `NginxIngressController portal-nginx`, não o `ingress-nginx` da comunidade. O recall do portal fala em "ingress-nginx" | "Managed NGINX through the AKS application routing add-on" |
| Imagem sem registry | `platform.values.yaml` vazio (gerado a partir do Terraform) → `customer-portal-api:bootstrap` | "The render is static; platform values come from Terraform outputs" |
| Tag `bootstrap` | Nenhum PR de deploy foi aberto ainda | "The pipeline has not produced a release yet" |
| HPA × `replicas` | O Deployment da API não declara `replicas` | "The HPA owns the replica count" |
| HPA 1 + PDB 1 em dev | Dreno de nó trava no upgrade | "A PDB must leave room for at least one eviction" |
| NetworkPolicy | Só o ingress, monitoramento e o smoke Job chegam à porta 8080 | "A timeout from a debug pod may be the network policy, not the app" |
| Tier, zonas e saída | `sku_tier = "Free"`, nenhum `zones`, `outbound_type = "loadBalancer"` sem firewall nem route table | "This is a lab trade-off; here is what production would need" (seção 3.7.8) |
| `kubectl get endpoints` | Funciona, mas está depreciado | "I use EndpointSlices" |
| Contas locais | `local_account_disabled = true` | "Cluster access goes through Entra ID and Azure RBAC" |
| Cluster | `40-aks` está **escrito**, não aplicado. O crédito do Azure vence em **13/11** | "Designed and written; validated offline" |

---

## 9. Como refazer sozinho (checklist)

- [ ] Responder o recall **sem consultar**.
- [ ] Passo 1: tabela de rotas com status de sucesso e falha e quem chama cada uma.
- [ ] Seção 3.1: desenhar a hierarquia namespace → Deployment → ReplicaSet → Pod, com HPA, Service e PDB, sem olhar.
- [ ] Seção 3.7: desenhar control plane × nós, contar a viagem de um deploy em cinco passos e falar o quadro lab × produção.
- [ ] Passo 2: desenhar host → Ingress → Service → Pod; inventariar os 11 objetos; rodar `helm lint` e `helm template` e dizer o que **não** provam.
- [ ] Passo 3: as três identidades (kubelet, aplicação, pessoa) e seus papéis.
- [ ] Passo 4: runbook por camada, com o ramo de readiness como primeira hipótese.
- [ ] Passo 5: os três endpoints para um não técnico.
- [ ] Passo 6 (opcional): os três `ErrImagePull`.
- [ ] Falar 60–90 s em inglês, sem ler, e registrar o feedback.

**Próximo:** [R8 — GitOps e Argo CD](R8-gitops-argocd.md). A evidência ao vivo do AKS fica para as sessões C009–C015.
