output "bucket_name" {
  description = "Name of the team's S3 bucket."
  value       = aws_s3_bucket.this.id
}

output "bucket_arn" {
  description = "ARN of the team's S3 bucket."
  value       = aws_s3_bucket.this.arn
}

output "role_arn" {
  description = "ARN of the IAM role the service account assumes."
  value       = aws_iam_role.this.arn
}
