variable "team" {
  description = "Team name. Used in the bucket and role names, so it must be a valid S3 bucket name fragment."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]*[a-z0-9]$", var.team)) && length(var.team) >= 3
    error_message = "team must be at least 3 characters, use only lowercase letters, digits and hyphens, and start and end with a letter or digit (no uppercase, no underscores, no dots)."
  }

  validation {
    condition     = !can(regex("--", var.team))
    error_message = "team must not contain consecutive hyphens ('--'); S3 reserves some names containing them."
  }
}

variable "namespace" {
  description = "Kubernetes namespace of the service account that gets access."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.namespace))
    error_message = "namespace must be a valid Kubernetes namespace (DNS-1123 label: lowercase letters, digits and hyphens, max 63 characters). Wildcards are not allowed."
  }
}

variable "service_account" {
  description = "Name of the Kubernetes service account that gets access. Only this one can assume the role."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$", var.service_account))
    error_message = "service_account must be a valid Kubernetes service account name (lowercase letters, digits, '-' and '.', max 253 characters). Wildcards are not allowed."
  }
}

variable "oidc_provider_arn" {
  description = "ARN of the IAM OIDC provider registered for the cluster (one per cluster, created outside this module)."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:oidc-provider/.+$", var.oidc_provider_arn))
    error_message = "oidc_provider_arn must be an IAM OIDC provider ARN, like arn:aws:iam::123456789012:oidc-provider/oidc.example.com/k3s."
  }
}

variable "oidc_issuer_url" {
  description = "Issuer URL of the cluster's service account tokens, exactly as in the OIDC provider and the token 'iss' claim (https://..., no trailing slash)."
  type        = string

  validation {
    condition     = can(regex("^https://[^/]+(/[^/]+)*$", var.oidc_issuer_url))
    error_message = "oidc_issuer_url must start with https:// and must not end with a slash, like https://oidc.example.com/k3s."
  }

  validation {
    condition     = endswith(var.oidc_provider_arn, trimprefix(var.oidc_issuer_url, "https://"))
    error_message = "oidc_issuer_url does not match oidc_provider_arn: the ARN must end with the issuer URL without 'https://'. A mismatch would create a role nobody can assume."
  }
}

variable "bucket_suffix" {
  description = "Optional suffix for the bucket name. S3 names are global, so use it (for example the AWS account ID) if '<team>-data' is already taken."
  type        = string
  default     = ""

  validation {
    condition     = var.bucket_suffix == "" || can(regex("^[a-z0-9][a-z0-9-]*[a-z0-9]$", var.bucket_suffix))
    error_message = "bucket_suffix must be empty or use only lowercase letters, digits and hyphens, starting and ending with a letter or digit."
  }

  validation {
    condition     = length(join("-", compact([var.team, "data", var.bucket_suffix]))) <= 63
    error_message = "The bucket name '<team>-data[-<bucket_suffix>]' must be at most 63 characters. Shorten team or bucket_suffix."
  }
}

variable "allow_delete" {
  description = "Whether the role may delete objects. Off by default: 'read and write' is read as get and put only."
  type        = bool
  default     = false
}

variable "force_destroy" {
  description = "Allow terraform destroy to delete the bucket even if it still has objects. Off by default to avoid losing data."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to the resources that support them."
  type        = map(string)
  default     = {}
}
