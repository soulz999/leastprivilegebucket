# Guia do exercício CLOUD-1: Least-privilege bucket access

Documento de trabalho: regista o que o enunciado pede e os passos que foram feitos, por ordem.
Não é o `NOTES.md` da entrega (que tem de caber numa página). O ID da conta AWS aparece como `<ACCOUNT_ID>`.

## 1. O que o enunciado pede (`docs/CLOUD-1_-_Least-privilege_bucket_access.pdf`)

**Objetivo.** O serviço de uma equipa corre num cluster EKS e precisa de ler e escrever objetos num bucket
próprio, e em mais nada na conta AWS. Escrever Terraform que cria tudo o que é preciso, de forma
reutilizável para a equipa seguinte.

**Tem de criar:**

| # | Requisito | Onde está |
|---|---|---|
| 1 | Um bucket S3 para a equipa | `modules/team-bucket-access/s3.tf` |
| 2 | Um role IAM que **só** o service account do serviço pode assumir (IRSA ou Pod Identity, à escolha) | `modules/team-bucket-access/iam.tf` (IRSA) |
| 3 | Permissões limitadas aos objetos desse bucket | `iam.tf`, `data.aws_iam_policy_document.bucket_access` |
| 4 | Inputs: no mínimo team, namespace, service account, mais o que o cluster precisar | `variables.tf` (+ `oidc_provider_arn`, `oidc_issuer_url`) |
| 5 | Outputs: no mínimo o nome do bucket e o ARN do role | `outputs.tf` (`bucket_name`, `bucket_arn`, `role_arn`) |

**Validação e testes:**
- `terraform validate` tem de passar.
- Tem de se ver um `plan`. Não é preciso aplicar. Pode ser conta própria, LocalStack, ou credenciais dummy com
  `skip_credentials_validation`, `skip_requesting_account_id` e `skip_metadata_api_check`. **Dizer qual se usou.**
- Um input que não pode funcionar (por exemplo um team que não é nome de bucket válido) tem de **falhar no plan**
  com uma mensagem que diz o que corrigir.

**Restrições:** Terraform com o provider AWS; sob controlo de git; módulos públicos permitidos (dizer porquê e o
que se verificou neles); qualquer ferramenta ou IA, dizendo como se usou.

**O que entregar:**
- O repositório git em arquivo, **com a pasta `.git`**.
- Um ficheiro `NOTES.md` ou `README.md`, **no máximo uma página**, com: como correr; passos principais;
  pressupostos e decisões onde o enunciado era vago; uso de IA (ferramentas, para quê, o que se alterou ou
  rejeitou, como se verificou); melhorias com mais tempo, **por ordem de valor**.
- Se se usou um ficheiro de instruções para o assistente (`CLAUDE.md`), **deixá-lo no repositório**.
- Enviar ao recrutador.

**Regras de tempo e âmbito:** cerca de 1 hora, no máximo 2. Devolver em 3 dias de calendário. "Uma solução
pequena e acabada, com notas claras, vale mais do que uma grande." Onde algo for vago, decidir e escrever a decisão.

## 2. Decisões tomadas

| Decisão | Escolha | Porquê |
|---|---|---|
| Mecanismo de identidade | **IRSA (OIDC)** | O cluster de teste é k3s, e o Pod Identity só existe em EKS. O IRSA funciona nos dois. |
| Módulos públicos | **Nenhum** | São 8 recursos; escrevê-los mostra o que cada policy diz. |
| OIDC provider | **Fora do módulo** | É um por cluster e partilhado por todas as equipas. O módulo recebe o ARN e o issuer. |
| Ações S3 | `GetObject`, `PutObject` em `bucket/*`; `ListBucket` no bucket | Sem `ListBucket`, um `GetObject` de chave inexistente dá 403 em vez de 404. |
| `DeleteObject` | Desligado (`allow_delete = false`) | "Ler e escrever" lido como get e put. |
| Encriptação | SSE-S3 (AES256) | Sem custo nem chave a gerir; KMS fica como melhoria. |
| Nome do bucket | `<team>-data[-<bucket_suffix>]` | Os nomes S3 são globais; o sufixo evita colisões sem depender de `aws_caller_identity`. |
| Um role por chamada | `<team>-s3-access` | Mais simples; vários service accounts por equipa pedem o nome do role mais específico. |

**Trust policy (o ponto central).** Duas condições `StringEquals` limitam o role a **um** service account:
`<issuer>:sub = system:serviceaccount:<namespace>:<service_account>` (valor exato, nunca `StringLike` com `*`) e
`<issuer>:aud = sts.amazonaws.com`. As variáveis rejeitam `*` em namespace e service account.

## 3. Estrutura do repositório

```
CLAUDE.md                      instrução ao assistente: ler docs/ primeiro
docs/                          enunciado (PDF) e este guia
modules/team-bucket-access/    o módulo reutilizável
  versions.tf variables.tf iam.tf s3.tf outputs.tf
examples/basic/                chamada de exemplo ao módulo (provider + outputs)
oidc/                          ficheiros públicos do issuer do k3s (openid-configuration, keys.json)
k8s/                           ServiceAccount, pod de teste e script
```

## 4. Passos feitos

### 4.1 Módulo Terraform
1. `variables.tf` com validações: `team` (minúsculas, dígitos e hífenes, 3+ caracteres, sem `--`), `namespace` e
   `service_account` (nomes Kubernetes válidos, sem `*`), `bucket_suffix` (e nome final do bucket ≤ 63
   caracteres), `oidc_provider_arn` (forma de ARN de OIDC provider), `oidc_issuer_url` (começa por `https://`,
   sem `/` final, e **termina igual ao ARN**, senão o role nunca poderia ser assumido).
2. `iam.tf`: trust policy IRSA, permissions policy, role e policy inline.
3. `s3.tf`: bucket, public access block (4 bloqueios), ownership `BucketOwnerEnforced`, SSE-S3, versioning, e
   bucket policy que nega pedidos sem TLS.
4. `outputs.tf`: `bucket_name`, `bucket_arn`, `role_arn`.

### 4.2 Plan e validação
- `terraform init`, `fmt`, `validate`, `plan` em `examples/basic`.
- **Primeiro plan com credenciais dummy** (os três `skip_*`), sem conta. **Depois mudou-se para a conta real**
  (perfil AWS `terraform`, região `us-east-1`); o plan final foi feito contra a conta, e o exemplo já não tem
  credenciais hardcoded.
- Casos inválidos que falham no plan com mensagem clara: `team = "Pay_ments"`, `namespace = "*"`,
  `service_account = "*"`, `team` com 60 caracteres (nome do bucket > 63), issuer com `/` final ou `http://`,
  issuer que não corresponde ao ARN, ARN mal formado.

### 4.3 Laboratório no k3s (fora do que o enunciado avalia)
Para testar o IRSA de ponta a ponta num cluster que não é EKS:

1. **Service account.** `k8s/serviceaccount.yaml` cria o namespace `claude-lab` e o service account `s3-demo`,
   com a anotação `eks.amazonaws.com/role-arn` apontando para o **role** (não para o OIDC provider).
2. **Ficheiros do issuer.** A AWS tem de ler o discovery e as chaves num URL HTTPS público. O API server do k3s
   está fechado (porta 6443), por isso publicam-se dois ficheiros estáticos:
   ```bash
   kubectl get --raw /openid/v1/jwks > keys.json
   # openid-configuration: o discovery do cluster com issuer e jwks_uri trocados
   ```
   Confirmou-se que `keys.json` só tem campos públicos (`n`, `e`, `kid`, `alg`, `kty`, `use`; nunca `d`).
3. **Bucket do issuer** `k3s-oidc-1eab861a` (`us-east-1`), à parte dos buckets de dados. Block Public Access
   relaxado **só neste bucket** e policy a abrir leitura dos dois objetos:
   `/.well-known/openid-configuration` e `/keys.json`, com `Content-Type: application/json`.
4. **OIDC provider** criado na consola IAM:
   URL `https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com`, audience `sts.amazonaws.com`.
5. **Terraform apply** de `examples/basic` (8 recursos): bucket `claude-lab-data-1eab861a` com hardening, role
   `claude-lab-s3-access` e policy `bucket-access`.
6. **Configuração do k3s** (`/etc/rancher/k3s/config.yaml`, como root, seguida de `systemctl restart k3s`):
   ```yaml
   kube-apiserver-arg:
     - "service-account-issuer=https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com"   # assina
     - "service-account-issuer=https://kubernetes.default.svc.cluster.local"            # só valida
     - "service-account-jwks-uri=https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com/keys.json"
     - "api-audiences=https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com,https://kubernetes.default.svc.cluster.local,k3s"
   ```
   O primeiro `service-account-issuer` assina; os seguintes só validam, para os tokens já emitidos não
   morrerem. Verificação: `kubectl get --raw /.well-known/openid-configuration` passou a mostrar o issuer do S3.
7. **Pod de teste** `s3-test` (`python:3.12-slim`, `signal.pause()`), com o token **projetado à mão** porque
   não há webhook de pod identity no k3s: volume `serviceAccountToken` com `audience: sts.amazonaws.com`,
   mais `AWS_ROLE_ARN` e `AWS_WEB_IDENTITY_TOKEN_FILE`. O `boto3` lê isto sozinho.

### 4.4 Resultados do teste no pod
- **Antes** de reconfigurar o k3s: `token iss: https://kubernetes.default.svc.cluster.local` e
  `InvalidIdentityToken` (o `iss` não bate com o OIDC provider). Confirma que o problema era só o issuer.
- **Depois**: `iss` = URL do S3; `caller` = `assumed-role/claude-lab-s3-access/...`; escreveu
  `hello.txt` em `claude-lab-data-1eab861a`, leu-o de volta e listou-o.

### 4.5 Testes negativos de permissões (corridos no pod)
Com o role assumido, a partir do pod:

| Operação | Resultado |
|---|---|
| get e list no bucket da equipa | permitido |
| apagar no bucket da equipa | `AccessDenied` (`allow_delete = false`) |
| listar e `head_bucket` no bucket do issuer | `AccessDenied` / `403` |
| ler uma chave inexistente no bucket do issuer | `AccessDenied` (sem `ListBucket` o S3 não revela se existe) |
| listar todos os buckets da conta | `AccessDenied` |
| `iam:ListRoles` | `AccessDenied` |

**Falso alarme na primeira corrida:** o passo "ler de outro bucket" deu `allowed`, porque lia o `keys.json` do bucket
do issuer, que é público por policy (qualquer pessoa o lê). O teste foi corrigido para listar esse bucket, que um
bucket público não permite. Não eram permissões a mais no role.

### 4.6 `terraform test` e `tflint`
- `modules/team-bucket-access/tests/module.tftest.hcl`: **17 testes**, sem AWS (credenciais dummy com os três
  `skip_*`; o `mock_provider` não serve porque também simularia o `aws_iam_policy_document`). Cobrem nomes, trust
  policy (`sub`, `aud`, sem `StringLike`), permissões (só get/put/list, nunca `*`), delete opcional, hardening do
  bucket e 11 inputs inválidos. Correr: `terraform -chdir=modules/team-bucket-access init && ... test`.
- **Os testes falham quando devem**: com `Resource: "*"` ou `StringLike` no `sub`, a asserção respetiva falha.
- **Descoberta durante os testes:** a policy usava `aws_s3_bucket.this.arn`, desconhecido antes do `apply`, e por
  isso o plan mostrava `(known after apply)`: **quem avalia não via a policy no plan**. Passou a montar-se o ARN a
  partir do nome (`arn:<partição>:s3:::<nome>`), e o plan real continua `No changes` (JSON idêntico).
- `tflint` v0.66.0 (plugins `terraform` recommended e `aws` 0.40.0): módulo e exemplo sem problemas. Foi
  preciso acrescentar `required_providers` ao exemplo.

## 5. Como reproduzir

```bash
cd examples/basic
export AWS_PROFILE=<perfil>       # ou usar credenciais dummy (secção 7)
terraform init
terraform validate
terraform plan -out=plan.out
terraform apply plan.out          # opcional: o enunciado só exige o plan
```
Para usar o módulo noutra equipa, chamar o módulo com outro `team`, `namespace` e `service_account`, e os
**mesmos** `oidc_provider_arn` e `oidc_issuer_url` do cluster. Num EKS real, estes dois valores vêm do próprio
cluster (`aws_eks_cluster.identity[0].oidc[0].issuer`), e não é preciso o bucket do issuer.

## 6. O que NÃO foi verificado (estado atual)

- **Scanner de segurança** (`trivy`/`checkov`): não instalado nem corrido.
- **Pod Identity**: não implementado nem testado (só em EKS).
- **Cluster EKS real**: o teste foi num k3s; o módulo não distingue, mas a integração com EKS não foi exercitada.
- **Rotação das chaves do cluster**: manual; exige publicar as chaves antiga e nova durante a transição.

## 7. Desvios face ao enunciado, a dizer nas notas

- O enunciado fala de EKS; o laboratório foi k3s com IRSA. O módulo funciona para os dois.
- Fez-se `apply` (o enunciado só exige plan). Os recursos existem na conta, e o estado fica **local**
  (`terraform.tfstate`, ignorado pelo git).
- Com versioning ligado e `force_destroy = false`, um `terraform destroy` falha enquanto o bucket tiver objetos
  (`hello.txt`). Esvaziar primeiro, ou usar `force_destroy = true`.
- O bucket do issuer é público de propósito (só chaves públicas e metadados), e foi criado à mão, fora do Terraform.

## 8. Por fazer para a entrega

1. Opcional: correr um scanner de segurança (`trivy config` ou `checkov`) e registar o resultado.
2. Rever o `NOTES.md` (uma página; já escrito).
3. Commit (incluir `.terraform.lock.hcl`; o `.gitignore` já exclui `.terraform/`, `*.tfstate` e `plan.out`) e push.
4. Decidir se `docs/` (o PDF do enunciado) vai no arquivo enviado.

## 9. Melhorias, por ordem de valor

1. Testes automáticos (`terraform test`) e CI no GitLab com `fmt`, `validate` e `tflint`.
2. `key_prefix` e `existing_bucket_name`, para buckets partilhados entre equipas.
3. Módulo `cluster-oidc` para o OIDC provider (um por cluster).
4. KMS por equipa, lifecycle e logging de acesso.
5. Deny na bucket policy para qualquer principal que não seja o role da equipa (e os administradores).
6. Backend remoto para o estado, e `permissions boundary` nos roles.
7. Pod Identity como alternativa para EKS, atrás de uma variável.
