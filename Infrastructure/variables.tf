variable "amplify_github_token" {
  description = "GitHub token used by Amplify to access the application repository"
  type        = string
  sensitive   = true
}

variable "app_name" {
  description = "Application name used for shared infrastructure naming"
  type        = string
  default     = "pii"
}

variable "environment" {
  description = "Deployment environment"
  type        = string
  default     = "dev"
}

variable "aws_region" {
  description = "AWS region for resources in this root module"
  type        = string
  default     = "us-east-1"
}

variable "submit_lambda_s3_key" {
  description = "S3 key for the submit Lambda deployment package in the artifact bucket"
  type        = string
  default     = "lambdas/submit.zip"
}

variable "check_ticket_lambda_s3_key" {
  description = "S3 key for the check-ticket Lambda deployment package in the artifact bucket"
  type        = string
  default     = "lambdas/check-ticket.zip"
}

variable "normalizer_lambda_s3_key" {
  description = "S3 key for the normalizer Lambda deployment package in the artifact bucket"
  type        = string
  default     = "lambdas/normalizer.zip"
}

variable "merge_lambda_s3_key" {
  description = "S3 key for the merge Lambda deployment package in the artifact bucket"
  type        = string
  default     = "lambdas/merge.zip"
}

variable "pii_calculator_lambda_s3_key" {
  description = "S3 key for the PII calculator Lambda deployment package in the artifact bucket"
  type        = string
  default     = "lambdas/pii-calculator.zip"
}

variable "authorizer_cache_ttl_seconds" {
  description = "TTL in seconds for authorizer result caching"
  type        = number
  default     = 300
}

variable "frontend_origin" {
  description = "Actual frontend origin allowed to call the status API"
  type        = string
}

variable "upload_watcher_s3_key" {
  description = "S3 key of the verified upload watcher package"
  type        = string
  default     = "lambdas/upload-watcher.zip"
}


variable "upload_watcher_alarm_actions" {
  description = "SNS or other alarm action ARNs for watcher failures"
  type        = list(string)
  default     = []
}

variable "uploads_retention_days" {
  description = "Whole-day uploads retention, greater than the processing and recovery bound"
  type        = number
}

variable "uploads_max_processing_recovery_days" {
  description = "Operator-confirmed maximum processing and recovery duration in days"
  type        = number
}

variable "existing_s3_notifications_reviewed" {
  description = "Confirm all deployed bucket notification destinations were inspected and configured below"
  type        = bool
  default     = false
}

variable "existing_s3_eventbridge_notification" {
  type    = bool
  default = false
}

variable "existing_s3_lambda_notifications" {
  type = list(object({
    id            = string
    arn           = string
    events        = list(string)
    filter_prefix = optional(string)
    filter_suffix = optional(string)
  }))
  default = []
}

variable "existing_s3_queue_notifications" {
  type = list(object({
    id            = string
    arn           = string
    events        = list(string)
    filter_prefix = optional(string)
    filter_suffix = optional(string)
  }))
  default = []
}

variable "existing_s3_topic_notifications" {
  type = list(object({
    id            = string
    arn           = string
    events        = list(string)
    filter_prefix = optional(string)
    filter_suffix = optional(string)
  }))
  default = []
}

