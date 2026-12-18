variable "app_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "artifact_bucket_name" {
  type = string
}

variable "artifact_key" {
  type    = string
  default = "lambdas/upload-watcher.zip"
}

variable "artifact_object_version" {
  type    = string
  default = null
}

variable "uploads_bucket_name" {
  type = string
}

variable "uploads_bucket_arn" {
  type = string
}

variable "output_bucket_name" {
  type = string
}

variable "tickets_table_name" {
  type = string
}

variable "tickets_table_arn" {
  type = string
}

variable "state_machine_arn" {
  type = string
}

variable "source_account_id" {
  type = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.source_account_id))
    error_message = "source_account_id must be a 12-digit AWS account ID."
  }
}

variable "lambda_log_retention_days" {
  type    = number
  default = 30
}

variable "alarm_actions" {
  description = "Alarm action ARNs, such as an operational SNS topic."
  type        = list(string)
  default     = []
}