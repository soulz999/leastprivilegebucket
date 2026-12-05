# CLOUD-1: Least-privilege bucket access

Reusable Terraform module (`modules/team-bucket-access`) that gives one Kubernetes service account read/write
access to one S3 bucket, and nothing else. Example call: `examples/basic`. Longer working log: `docs/exercice_guide.md`.

## How to run
```bash
cd examples/basic
terraform init && terraform validate
terraform plan -out=plan.out     # then, optionally: terraform apply plan.out
terraform -chdir=../../modules/team-bucket-access init && terraform -chdir=../../modules/team-bucket-access test
```
Inputs: `team`, `namespace`, `service_account`, `oidc_provider_arn`, `oidc_issuer_url` (optional: `bucket_suffix`,
`allow_delete`, `force_destroy`, `tags`). Outputs: `bucket_name`, `bucket_arn`, `role_arn`.
Reuse for the next team: call the module again with other team, namespace and service account, same OIDC values.

## What it creates
- Bucket `<team>-data[-<suffix>]`: public access blocked, ACLs disabled, SSE-S3, versioning, TLS-only policy.
- IAM role `<team>-s3-access`. Trust policy (IRSA): federated OIDC principal, `sub` = exactly
  `system:serviceaccount:<ns>:<sa>` (StringEquals, no wildcards) and `aud` = `sts.amazonaws.com`.
- Permissions: `GetObject`/`PutObject` on `bucket/*`, `ListBucket` on the bucket. No `*` resources.

## Main steps
1. Wrote the module and its input validations (bad team/namespace/service account, `*`, name over 63 chars,
   issuer not matching the provider ARN all fail at plan time with a message saying what to fix).
2. `validate` and `plan`: first with dummy credentials (the three `skip_*` flags), then against my own AWS account.
3. `terraform test` (17 tests, no AWS needed) and `tflint`: both clean. I checked the tests fail when they should
   (policy widened to `Resource: "*"`, `StringLike` on `sub`).
4. Applied it and tested end to end from a pod on a k3s cluster (see below).

## Decisions and assumptions
- **IRSA, not Pod Identity.** My test cluster is k3s, and Pod Identity only exists on EKS. IRSA works on both; on EKS
  only the two OIDC inputs change (they come from the cluster).
- **OIDC provider is an input, not created here:** one per cluster, shared by all teams.
- **No public modules:** about eight resources, clearer to write and review directly.
- **Policy ARN is built from the bucket name**, not read from the resource, so the policy is readable in the plan.
- **No delete:** "read and write" is read as get and put. `allow_delete = true` adds `DeleteObject`.
- **One role and one bucket per module call.** A shared bucket would need a key prefix per team (not built).
- **k3s test setup (outside the module):** AWS must fetch the OIDC discovery document over public HTTPS, and the
  k3s API is closed, so I published `openid-configuration` and `keys.json` (public keys only) in a small public S3
  bucket and set `service-account-issuer` on the k3s API server. The token is projected by hand (no webhook).
- Result: the pod assumed the role, wrote and read an object in its bucket. Denied as expected: delete, list or
  head of another bucket, list all buckets, `iam:ListRoles`. (A first "read another bucket" check passed only
  because that bucket's two OIDC files are public; I fixed the test, the role had no extra access.)

## How I used AI
Claude Code (Claude Sonnet 5.5) in the terminal, for: scaffolding the module and validations, comparing IRSA and
Pod Identity, the k3s OIDC setup, the test pod, and these docs. Changes and rejections: I chose IRSA over its
Pod Identity suggestion because of k3s; I ran every AWS write and the server-side root changes myself; I caught
and fixed a wrong annotation (it had the provider ARN instead of the role ARN) by reading the cluster.
Checked with `validate`, plans, invalid-input cases and the real pod run, not by trusting the generated code.

## Not verified
- No security scanner (trivy/checkov) was run.
- Not run on a real EKS cluster. State is local; the apply left real resources in my account.

## What I would improve, most valuable first
1. Automated tests (`terraform test`) and CI (fmt, validate, tflint).
2. `key_prefix` and `existing_bucket_name` for shared buckets, with one role per consumer.
3. A `cluster-oidc` module for the OIDC provider and its issuer hosting.
4. KMS per team, lifecycle rules and access logging.
5. A bucket-policy deny for principals other than the team role (with an admin exception).
6. Remote state, permissions boundary on the roles, Pod Identity as an option for EKS.
