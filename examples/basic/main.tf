terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 7.0"
    }
  }
}

# Credentials come from the default AWS chain (AWS_PROFILE, env vars, SSO...).
# Nothing is hardcoded here.
provider "aws" {
  region = var.region
}

variable "region" {
  type    = string
  default = "us-east-1"
}

module "team_bucket_access" {
  source = "../../modules/team-bucket-access"

  team            = "claude-lab"
  namespace       = "claude-lab"
  service_account = "s3-demo"
  bucket_suffix   = "1eab861a"

  # OIDC provider of the k3s cluster (issuer files hosted in S3).
  oidc_provider_arn = "arn:aws:iam::123456789012:oidc-provider/k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com"
  oidc_issuer_url   = "https://k3s-oidc-1eab861a.s3.us-east-1.amazonaws.com"
}

output "bucket_name" {
  value = module.team_bucket_access.bucket_name
}

output "role_arn" {
  value = module.team_bucket_access.role_arn
}
