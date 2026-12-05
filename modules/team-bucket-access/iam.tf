data "aws_partition" "current" {}

locals {
  bucket_name = join("-", compact([var.team, "data", var.bucket_suffix]))

  # Built from the name, not read from aws_s3_bucket.this.arn: this way the
  # policy JSON is known at plan time, so a reviewer can read it in the plan.
  bucket_arn = "arn:${data.aws_partition.current.partition}:s3:::${local.bucket_name}"
  role_name  = "${var.team}-s3-access"

  # The OIDC condition keys use the issuer without the "https://" scheme.
  oidc_issuer = trimprefix(var.oidc_issuer_url, "https://")

  object_actions = concat(
    ["s3:GetObject", "s3:PutObject"],
    var.allow_delete ? ["s3:DeleteObject"] : [],
  )
}

# Trust policy for IRSA (OIDC). Two conditions pin the role to a single service
# account: "sub" is exact (StringEquals, no wildcards) and "aud" must be STS.
# Without "aud", a token issued for another audience could be accepted.
data "aws_iam_policy_document" "trust" {
  statement {
    sid     = "AllowServiceAccountOnly"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:sub"
      values   = ["system:serviceaccount:${var.namespace}:${var.service_account}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

# Access limited to this one bucket: the objects in it, and listing it.
data "aws_iam_policy_document" "bucket_access" {
  statement {
    sid       = "ReadWriteObjects"
    effect    = "Allow"
    actions   = local.object_actions
    resources = ["${local.bucket_arn}/*"]
  }

  # Without ListBucket, GetObject on a missing key returns 403 instead of 404.
  statement {
    sid       = "ListBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [local.bucket_arn]
  }
}

resource "aws_iam_role" "this" {
  name               = local.role_name
  description        = "S3 access to ${local.bucket_name} for ${var.namespace}/${var.service_account}"
  assume_role_policy = data.aws_iam_policy_document.trust.json
  tags               = var.tags
}

resource "aws_iam_role_policy" "bucket_access" {
  name   = "bucket-access"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.bucket_access.json
}
