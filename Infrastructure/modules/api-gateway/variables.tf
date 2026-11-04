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