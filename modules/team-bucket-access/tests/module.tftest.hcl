# Runs without an AWS account: dummy credentials and the three skip_* flags.
# IAM policy documents are computed locally, so they can be asserted on.

provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "dummy"
  secret_key                  = "dummy"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

variables {
  team              = "payments"
  namespace         = "payments"
  service_account   = "payments-api"
  oidc_provider_arn = "arn:aws:iam::123456789012:oidc-provider/oidc.example.com/k3s"
  oidc_issuer_url   = "https://oidc.example.com/k3s"
}

# ---------------------------------------------------------------- happy path

run "names_and_outputs" {
  command = plan

  assert {
    condition     = aws_s3_bucket.this.bucket == "payments-data"
    error_message = "Bucket should be named <team>-data."
  }

  assert {
    condition     = aws_iam_role.this.name == "payments-s3-access"
    error_message = "Role should be named <team>-s3-access."
  }
}

run "bucket_suffix_is_appended" {
  command = plan

  variables {
    bucket_suffix = "a1b2c3d4"
  }

  assert {
    condition     = aws_s3_bucket.this.bucket == "payments-data-a1b2c3d4"
    error_message = "Suffix should be appended to the bucket name."
  }
}

run "trust_policy_pins_one_service_account" {
  command = plan

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Action == "sts:AssumeRoleWithWebIdentity"
    error_message = "The role must only be assumable with a web identity token."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Principal.Federated == var.oidc_provider_arn
    error_message = "The trusted principal must be the cluster's OIDC provider."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition.StringEquals["oidc.example.com/k3s:sub"] == "system:serviceaccount:payments:payments-api"
    error_message = "The sub condition must be exactly namespace and service account."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition.StringEquals["oidc.example.com/k3s:aud"] == "sts.amazonaws.com"
    error_message = "The aud condition must be sts.amazonaws.com."
  }

  # No wildcard condition operators that could widen the trust.
  assert {
    condition     = !contains(keys(jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition), "StringLike")
    error_message = "The trust policy must not use StringLike."
  }
}

run "permissions_are_limited_to_the_bucket" {
  command = plan

  assert {
    condition = toset(flatten([for s in jsondecode(aws_iam_role_policy.bucket_access.policy).Statement : s.Action])) == toset([
      "s3:GetObject", "s3:PutObject", "s3:ListBucket",
    ])
    error_message = "By default only get, put and list are allowed (no delete, no s3:*)."
  }

  assert {
    condition = alltrue([
      for r in flatten([for s in jsondecode(aws_iam_role_policy.bucket_access.policy).Statement : s.Resource]) :
      r == "arn:aws:s3:::payments-data" || r == "arn:aws:s3:::payments-data/*"
    ])
    error_message = "Every resource must be the team bucket or its objects, never '*'."
  }
}

run "delete_is_opt_in" {
  command = plan

  variables {
    allow_delete = true
  }

  assert {
    condition     = contains(flatten([for s in jsondecode(aws_iam_role_policy.bucket_access.policy).Statement : s.Action]), "s3:DeleteObject")
    error_message = "allow_delete = true should add s3:DeleteObject."
  }
}

run "bucket_is_hardened" {
  command = plan

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.this.block_public_acls,
      aws_s3_bucket_public_access_block.this.block_public_policy,
      aws_s3_bucket_public_access_block.this.ignore_public_acls,
      aws_s3_bucket_public_access_block.this.restrict_public_buckets,
    ])
    error_message = "All four public access blocks must be on."
  }

  assert {
    condition     = aws_s3_bucket_versioning.this.versioning_configuration[0].status == "Enabled"
    error_message = "Versioning must be enabled."
  }

  assert {
    condition     = aws_s3_bucket_ownership_controls.this.rule[0].object_ownership == "BucketOwnerEnforced"
    error_message = "ACLs must be disabled (BucketOwnerEnforced)."
  }

  assert {
    condition     = !aws_s3_bucket.this.force_destroy
    error_message = "force_destroy must be off by default."
  }
}

# ---------------------------------------------------- inputs that must fail

run "rejects_uppercase_team" {
  command = plan
  variables {
    team = "Payments"
  }
  expect_failures = [var.team]
}

run "rejects_underscore_in_team" {
  command = plan
  variables {
    team = "pay_ments"
  }
  expect_failures = [var.team]
}

run "rejects_too_short_team" {
  command = plan
  variables {
    team = "ab"
  }
  expect_failures = [var.team]
}

run "rejects_double_hyphen_in_team" {
  command = plan
  variables {
    team = "pay--ments"
  }
  expect_failures = [var.team]
}

run "rejects_bucket_name_over_63_characters" {
  command = plan
  variables {
    team = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }
  expect_failures = [var.bucket_suffix]
}

run "rejects_wildcard_namespace" {
  command = plan
  variables {
    namespace = "*"
  }
  expect_failures = [var.namespace]
}

run "rejects_wildcard_service_account" {
  command = plan
  variables {
    service_account = "*"
  }
  expect_failures = [var.service_account]
}

run "rejects_issuer_with_trailing_slash" {
  command = plan
  variables {
    oidc_issuer_url = "https://oidc.example.com/k3s/"
  }
  expect_failures = [var.oidc_issuer_url]
}

run "rejects_http_issuer" {
  command = plan
  variables {
    oidc_issuer_url = "http://oidc.example.com/k3s"
  }
  expect_failures = [var.oidc_issuer_url]
}

run "rejects_issuer_that_does_not_match_the_provider_arn" {
  command = plan
  variables {
    oidc_issuer_url = "https://other.example.com/k3s"
  }
  expect_failures = [var.oidc_issuer_url]
}

run "rejects_malformed_provider_arn" {
  command = plan
  variables {
    oidc_provider_arn = "not-an-arn"
  }
  expect_failures = [var.oidc_provider_arn]
}
