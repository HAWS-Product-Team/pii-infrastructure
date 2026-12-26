variable "app_name" {
  type        = string
  description = "Application name prefix"
  default     = "pii"
}

variable "environment" {
  type        = string
  description = "Target deployment environment"
  default     = "dev"
}

variable "artifact_bucket_name" {
  type        = string
  description = "S3 bucket containing the Lambda package"
}

variable "artifact_versioning_enabled" {
  type = bool
}

variable "check_ticket_lambda_s3_key" {
  type        = string
  description = "S3 key for the check-ticket Lambda zip artifact"
  default     = "lambdas/check-ticket.zip"
}

variable "tickets_table_name" {
  type        = string
  description = "Name of the DynamoDB tickets table"
}

variable "tickets_table_arn" {
  type        = string
  description = "ARN of the DynamoDB tickets table for IAM scoping"
}

variable "lambda_log_retention_days" {
  type        = number
  description = "CloudWatch log retention period in days"
  default     = 3
}

variable "authorizer_log_level" {
  type        = string
  description = "Python logging level (INFO, DEBUG, etc.)"
  default     = "INFO"
}
