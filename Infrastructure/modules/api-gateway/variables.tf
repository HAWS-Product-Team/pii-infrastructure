variable "app_name" {
  type        = string
  description = "Application name"
}

variable "environment" {
  type        = string
  description = "Environment name"
}

variable "sqs_queue_arn" {
  type        = string
  description = "ARN to queue"
}

variable "submit_lambda_invoke_arn" {
  type        = string
  description = "API Gateway invocation ARN for the submit Lambda function"
}

variable "submit_lambda_function_name" {
  type        = string
  description = "Function name of the submit Lambda function"
}

variable "status_lambda_invoke_arn" {
  type        = string
  description = "API Gateway invocation ARN for the status Lambda function"
}

variable "status_lambda_function_name" {
  type        = string
  description = "Function name of the status Lambda function"
}

variable "frontend_origin" {
  type        = string
  description = "Frontend origin allowed to access the status endpoint"

  validation {
    condition     = can(regex("^https?://[A-Za-z0-9.-]+(:[0-9]+)?$", var.frontend_origin))
    error_message = "frontend_origin must be a single HTTP or HTTPS origin without a trailing slash."
  }
}

variable "check_ticket_lambda_arn" {
  type        = string
  description = "ARN of the check-ticket Lambda function"
}

variable "check_ticket_lambda_invoke_arn" {
  type        = string
  description = "API Gateway invocation ARN for the check-ticket Lambda function"
}

variable "authorizer_cache_ttl_seconds" {
  type        = number
  description = "TTL in seconds for authorizer result caching"
  default     = 300
}