# SETUP_LABCLUSTER: montar o laboratório IRSA no k3s, do zero

Documento de estudo. Explica **porque** é preciso o bucket `k3s-oidc-1eab861a` e o OIDC provider, e dá os
comandos por ordem. O ID da conta AWS aparece como `<ACCOUNT_ID>`.

> **Aviso de honestidade.** O bucket do issuer e o OIDC provider foram criados **à mão** (consola), e os comandos
> exatos não ficaram guardados. Os comandos abaixo foram **reconstruídos** a partir de `docs/exercice_guide.md`
> (secção 4.3) e dos ficheiros em `oidc/`, e não foram re-executados. Se um passo falhar, confirmar na consola
> o que existe e ajustar.

---

## 1. A ideia em 5 linhas

1. O pod tem um **token** (um JWT) assinado pelo cluster. Dentro dele diz: "sou o service account `s3-demo` do
   namespace `claude-lab`" (`sub`) e quem o emitiu (`iss`).
2. O pod apresenta esse token à AWS (STS `AssumeRoleWithWebIdentity`) e pede para assumir o role
   `claude-lab-s3-access`.
3. A AWS só aceita se **confiar em quem emitiu o token**. Essa confiança é o **OIDC provider** registado no IAM.
4. Para validar a assinatura, a AWS vai buscar as **chaves públicas** do cluster ao URL do issuer, por HTTPS
   público: `<issuer>/.well-known/openid-configuration` e o `jwks_uri` que lá vem.
5. Num **EKS** a AWS já publica isto por nós. Num **k3s** o API server está fechado (porta 6443), por isso
   publicamos nós esses dois ficheiros num bucket S3 e dizemos ao k3s para usar esse URL como issuer.

Resumo: **o bucket `k3s-oidc-...` é só um servidor web estático** para dois ficheiros de chaves públicas.
Não guarda dados da equipa. Os dados vão para o outro bucket, `claude-lab-data-...`, criado pelo Terraform.

```
pod ──token(iss=URL do S3)──► AWS STS ──vai ler──► bucket k3s-oidc-... (openid-configuration + keys.json)
                                  │
                                  └─ confia? Só se existir um OIDC provider com esse URL no IAM
```

## 2. Ordem dos passos

| # | Passo | Onde | Como |
|---|---|---|---|
| 1 | Exportar as chaves públicas do cluster | terminal (kubectl) | secção 3 |
| 2 | Criar o bucket do issuer e abri-lo para leitura | AWS CLI ou consola | secção 4 |
| 3 | Publicar `keys.json` e `openid-configuration` | AWS CLI | secção 5 |
| 4 | Criar o OIDC provider no IAM | **consola** (ou CLI) | secção 6 |
| 5 | `terraform apply` (bucket de dados + role) | terminal | secção 7 |
| 6 | Dizer ao k3s para usar o novo issuer | root no nó do k3s | secção 8 |
| 7 | Criar service account e pod de teste | kubectl | secção 9 |
| 8 | Correr os testes | kubectl exec | secção 10 |

A ordem importa: o Terraform precisa do **ARN do OIDC provider** (passo 4) como input, e o k3s só pode passar a
assinar com o novo issuer (passo 6) depois de o URL existir.

Variáveis usadas abaixo:

```bash
export AWS_PROFILE=terraform
export AWS_REGION=us-east-1
export OIDC_BUCKET=k3s-oidc-1eab861a
export ISSUER=https://${OIDC_BUCKET}.s3.${AWS_REGION}.amazonaws.com
```

O sufixo `1eab861a` torna o nome globalmente único (os nomes S3 são globais). Se o bucket já existir noutra conta,
escolher outro sufixo e atualizar `oidc_issuer_url`, `oidc_provider_arn`, `bucket_suffix` e os YAML de `k8s/`.

## 3. Exportar as chaves públicas do cluster

```bash
mkdir -p oidc && cd oidc

# chaves públicas de assinatura do cluster
kubectl get --raw /openid/v1/jwks > keys.json

# verificar que só há campos públicos (n, e, kid, alg, kty, use) e NUNCA "d"
grep -c '"d"' keys.json   # tem de dar 0
```

Agora o ficheiro de discovery. Parte-se do que o cluster devolve e trocam-se dois campos:

```bash
kubectl get --raw /.well-known/openid-configuration \
  | jq --arg iss "$ISSUER" '.issuer = $iss | .jwks_uri = ($iss + "/keys.json")' \
  > openid-configuration

cat openid-configuration
```

O resultado final tem de ser equivalente ao que está em `oidc/openid-configuration`:

```json
{
  "issuer": "https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com",
  "jwks_uri": "https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com/keys.json",
  "response_types_supported": ["id_token"],
  "subject_types_supported": ["public"],
  "id_token_signing_alg_values_supported": ["RS256"]
}
```

Porque se trocam: o `issuer` tem de ser **exatamente** o URL do S3 (sem `/` no fim). A AWS compara-o com o
`iss` do token e com o URL do OIDC provider.

## 4. Criar o bucket do issuer

Este bucket é **público de propósito**, mas só para leitura de dois ficheiros com chaves públicas. Fica separado
dos buckets de dados, e é por isso que o Block Public Access só é relaxado aqui.

```bash
# em us-east-1 NÃO se passa LocationConstraint
aws s3api create-bucket --bucket "$OIDC_BUCKET" --region "$AWS_REGION"

# relaxar só o que impede uma bucket policy pública (as ACLs continuam bloqueadas)
aws s3api put-public-access-block --bucket "$OIDC_BUCKET" \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=false,RestrictPublicBuckets=false

# policy: qualquer pessoa pode LER exatamente estes dois objetos, e mais nada
aws s3api put-bucket-policy --bucket "$OIDC_BUCKET" --policy "{
  \"Version\": \"2012-10-17\",
  \"Statement\": [{
    \"Sid\": \"PublicReadOidcFiles\",
    \"Effect\": \"Allow\",
    \"Principal\": \"*\",
    \"Action\": \"s3:GetObject\",
    \"Resource\": [
      \"arn:aws:s3:::${OIDC_BUCKET}/.well-known/openid-configuration\",
      \"arn:aws:s3:::${OIDC_BUCKET}/keys.json\"
    ]
  }]
}"
```

Na consola o equivalente é: S3 → Create bucket → região `us-east-1` → em *Block Public Access* desmarcar
"Block public access to buckets and objects granted through new public bucket or access point policies" e
"Block public and cross-account access ... through any public bucket or access point policies" → depois,
no separador *Permissions* → *Bucket policy*, colar o JSON acima (com o nome do bucket).

## 5. Publicar os dois ficheiros

O `Content-Type` tem de ser `application/json`, senão alguns clientes recusam a resposta.

```bash
aws s3 cp oidc/openid-configuration "s3://${OIDC_BUCKET}/.well-known/openid-configuration" \
  --content-type application/json
aws s3 cp oidc/keys.json "s3://${OIDC_BUCKET}/keys.json" \
  --content-type application/json
```

Testar como um anónimo (sem credenciais), que é o que a AWS vai fazer:

```bash
curl -s "${ISSUER}/.well-known/openid-configuration"
curl -s "${ISSUER}/keys.json"
```

Se isto não devolver o JSON, **não avançar**: o OIDC provider não vai funcionar. Causas habituais: Block Public
Access ainda ativo, policy com o nome do bucket errado, ou o objeto não existe.

## 6. Criar o OIDC provider no IAM (o passo feito "à mão")

O OIDC provider é a **declaração de confiança**: "a conta AWS confia em tokens emitidos por este URL".

**Na consola:**

1. IAM → **Identity providers** → **Add provider**
2. **Provider type**: `OpenID Connect`
3. **Provider URL**: `https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com` (sem `/` no fim)
4. **Audience**: `sts.amazonaws.com`
5. A consola pode oferecer **Get thumbprint**; usar o valor sugerido. (Para URLs com certificado de uma CA
   conhecida, como o S3, a AWS valida a cadeia por si.)
6. **Add provider**
7. Abrir o provider criado e **copiar o ARN**. Tem esta forma:
   `arn:aws:iam::<ACCOUNT_ID>:oidc-provider/k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com`

**Equivalente em CLI:**

```bash
aws iam create-open-id-connect-provider \
  --url "$ISSUER" \
  --client-id-list sts.amazonaws.com
```

O ARN devolvido vai para `oidc_provider_arn` em `examples/basic/main.tf`. O módulo valida que o `oidc_issuer_url`
**termina igual** ao ARN, porque senão o role nunca poderia ser assumido.

> O audience `sts.amazonaws.com` tem de bater com o `audience` do token projetado no pod
> (`k8s/pod-python-test.yaml`) e com a condição `aud` da trust policy do role.

## 7. Terraform: bucket de dados + role

```bash
cd examples/basic
export AWS_PROFILE=terraform
terraform init
terraform validate
terraform plan -out=plan.out
terraform apply plan.out        # 8 recursos
terraform output
```

Cria `claude-lab-data-1eab861a` (com hardening) e o role `claude-lab-s3-access`, cuja trust policy só deixa
assumir o service account `claude-lab/s3-demo`, com duas condições `StringEquals` (`sub` e `aud`).

## 8. Configurar o k3s para usar o novo issuer

Até aqui o cluster ainda assina os tokens com `iss = https://kubernetes.default.svc.cluster.local`, e a AWS rejeita
com `InvalidIdentityToken`. Corrigir (**no nó do k3s, como root**):

```yaml
# /etc/rancher/k3s/config.yaml   (se já existir, juntar a este ficheiro em vez de o substituir)
kube-apiserver-arg:
  - "service-account-issuer=https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com"   # este assina
  - "service-account-issuer=https://kubernetes.default.svc.cluster.local"            # este só valida
  - "service-account-jwks-uri=https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com/keys.json"
  - "api-audiences=https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com,https://kubernetes.default.svc.cluster.local,k3s"
```

```bash
sudo systemctl restart k3s
kubectl get --raw /.well-known/openid-configuration   # o issuer tem de ser o do S3
```

A **primeira** linha `service-account-issuer` é a que assina; as seguintes só validam, para que os tokens já
emitidos não deixem de funcionar. Os `api-audiences` têm de incluir o URL do issuer.

## 9. Service account e pod de teste

```bash
kubectl apply -f k8s/serviceaccount.yaml      # namespace claude-lab + service account s3-demo
kubectl apply -f k8s/pod-python-test.yaml     # pod s3-test + ConfigMap com o script
kubectl -n claude-lab wait --for=condition=Ready pod/s3-test --timeout=120s
```

Num EKS, um webhook injetaria o token sozinho a partir da anotação `eks.amazonaws.com/role-arn`. No k3s não há
webhook, por isso o pod **projeta o token à mão**: volume `serviceAccountToken` com `audience: sts.amazonaws.com`,
mais as variáveis `AWS_ROLE_ARN` e `AWS_WEB_IDENTITY_TOKEN_FILE`. O `boto3` lê isto sozinho.

## 10. Correr os testes

```bash
kubectl -n claude-lab exec s3-test -- python /scripts/test.py
```

Esperado:

| Passo | Resultado |
|---|---|
| `token iss` | o URL do S3 (se vier `kubernetes.default.svc...`, o passo 8 não pegou) |
| `sts get-caller-identity` | `assumed-role/claude-lab-s3-access/...` |
| escrever, ler e listar no bucket da equipa | permitido |
| apagar no bucket da equipa | `AccessDenied` (`allow_delete = false`) |
| listar o bucket do issuer | `AccessDenied` |

## 11. Se algo falhar

| Sintoma | Causa provável |
|---|---|
| `InvalidIdentityToken` | `iss` do token ≠ URL do OIDC provider (passo 8 por fazer), ou ficheiros do issuer inacessíveis |
| `AccessDenied` ao assumir o role | `sub`/`aud` não batem com a trust policy (namespace, service account ou audience) |
| `curl` ao issuer dá 403/404 | Block Public Access, policy ou caminho (`/.well-known/openid-configuration`) errados |
| plan do Terraform recusa o issuer | tem `/` no fim, é `http://`, ou não termina igual ao ARN do provider |
| `terraform destroy` falha com `BucketNotEmpty` | versioning ligado com objetos dentro: esvaziar as **versões** ou usar `force_destroy = true` |

## 12. Desmontar

```bash
# 1. dados e role (Terraform). Se o bucket tiver objetos, esvaziar as versões primeiro.
cd examples/basic && terraform destroy

# 2. o que foi feito à mão (o Terraform não conhece isto)
aws iam delete-open-id-connect-provider \
  --open-id-connect-provider-arn arn:aws:iam::<ACCOUNT_ID>:oidc-provider/k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com
aws s3 rm "s3://${OIDC_BUCKET}" --recursive
aws s3api delete-bucket --bucket "$OIDC_BUCKET"
```

Estado atual (fim da sessão de 5 dez 2026): o `terraform destroy` já apagou o bucket de dados e o role. O bucket
`k3s-oidc-1eab861a` e o OIDC provider **continuam na conta**, por isso os passos 2 a 4 só são precisos se
tiverem sido apagados.
