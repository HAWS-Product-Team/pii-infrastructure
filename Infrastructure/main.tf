terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    external = {
      source  = "hashicorp/external"
      version = "~> 2.0"
    }
  }
  required_version = ">= 1.3"
}


provider "aws" {
  region = "us-east-1"
  alias  = "use1"
}

provider "aws" {
  region = "us-east-1"
}

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name        = "HAWS-PII-VPC"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name        = "HAWS-PII-IGW"
    Environment = var.environment
    ManagedBy   = "terraform"
  }

}

data "aws_availability_zones" "available" {
  provider = aws.use1
}

resource "aws_subnet" "public_a" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = {
    Name        = "HAWS-PII-Public-A"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}


resource "aws_subnet" "public_b" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.2.0/24"
  availability_zone       = data.aws_availability_zones.available.names[1]
  map_public_ip_on_launch = true

  tags = {
    Name        = "HAWS-PII-Public-B"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}


resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name        = "HAWS-PII-Public-RT"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "aws_route_table_association" "public_a" {
  subnet_id      = aws_subnet.public_a.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_route_table_association" "public_b" {
  subnet_id      = aws_subnet.public_b.id
  route_table_id = aws_route_table.public_rt.id
}


resource "aws_route" "public_igw" {
  route_table_id         = aws_route_table.public_rt.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.igw.id
}

module "api_gateway" {
  source = "./modules/api-gateway"

  app_name                       = var.app_name
  environment                    = var.environment
  sqs_queue_arn                  = aws_sqs_queue.pii_queue.arn
  submit_lambda_invoke_arn       = module.submit.submit_lambda_invoke_arn
  submit_lambda_function_name    = module.submit.submit_lambda_function_name
  check_ticket_lambda_arn        = module.check_ticket.check_ticket_lambda_arn
  check_ticket_lambda_invoke_arn = module.check_ticket.check_ticket_lambda_invoke_arn
  authorizer_cache_ttl_seconds   = var.authorizer_cache_ttl_seconds
  status_lambda_invoke_arn       = module.upload_watcher.status_invoke_arn
  status_lambda_function_name    = module.upload_watcher.function_names["status"]
  frontend_origin                = var.frontend_origin
}

module "check_ticket" {
  source = "./modules/check-ticket"

  app_name                    = var.app_name
  environment                 = var.environment
  artifact_bucket_name        = "${var.app_name}-lambdas-${var.environment}"
  artifact_versioning_enabled = data.external.artifact_versioning.result.status == "Enabled"
  check_ticket_lambda_s3_key  = var.check_ticket_lambda_s3_key
  tickets_table_name          = module.submit.tickets_table_name
  tickets_table_arn           = module.submit.tickets_table_arn
  lambda_log_retention_days   = 3
}

module "submit" {
  source = "./modules/submit"

  app_name                    = var.app_name
  environment                 = var.environment
  uploads_bucket_name         = module.datapipeline.input_bucket_name
  uploads_bucket_arn          = module.datapipeline.input_bucket_arn
  artifact_bucket_name        = "${var.app_name}-lambdas-${var.environment}"
  artifact_versioning_enabled = data.external.artifact_versioning.result.status == "Enabled"
  submit_lambda_s3_key        = var.submit_lambda_s3_key
}

module "datapipeline" {
  source = "./modules/datapipeline"

  environment                 = var.environment
  app_name                    = var.app_name
  aws_region                  = var.aws_region
  artifact_bucket_name        = "${var.app_name}-lambdas-${var.environment}"
  artifact_versioning_enabled = data.external.artifact_versioning.result.status == "Enabled"

  normalizer_lambda_s3_key     = var.normalizer_lambda_s3_key
  merge_lambda_s3_key          = var.merge_lambda_s3_key
  pii_calculator_lambda_s3_key = var.pii_calculator_lambda_s3_key

  tickets_table_name = module.submit.tickets_table_name
  tickets_table_arn  = module.submit.tickets_table_arn

  uploads_retention_days               = var.uploads_retention_days
  uploads_max_processing_recovery_days = var.uploads_max_processing_recovery_days

  existing_vpc_id = aws_vpc.main.id

  existing_subnet_ids = [
    aws_subnet.public_a.id,
    aws_subnet.public_b.id
  ]
}

data "aws_caller_identity" "current" {}

module "upload_watcher" {
  source = "./modules/upload-watcher"

  app_name                    = var.app_name
  environment                 = var.environment
  artifact_bucket_name        = "${var.app_name}-lambdas-${var.environment}"
  artifact_versioning_enabled = data.external.artifact_versioning.result.status == "Enabled"
  artifact_key                = var.upload_watcher_s3_key
  uploads_bucket_name         = module.datapipeline.input_bucket_name
  uploads_bucket_arn          = module.datapipeline.input_bucket_arn
  output_bucket_name          = module.datapipeline.output_bucket_name
  tickets_table_name          = module.submit.tickets_table_name
  tickets_table_arn           = module.submit.tickets_table_arn
  state_machine_arn           = module.datapipeline.state_machine_arn
  source_account_id           = data.aws_caller_identity.current.account_id
  alarm_actions               = var.upload_watcher_alarm_actions
}

resource "aws_s3_bucket_notification" "upload_watcher" {
  bucket      = module.datapipeline.input_bucket_name
  eventbridge = var.existing_s3_eventbridge_notification

  lambda_function {
    lambda_function_arn = module.upload_watcher.function_arns["watcher"]
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "uploads/"
  }

  dynamic "lambda_function" {
    for_each = var.existing_s3_lambda_notifications
    content {
      id                  = lambda_function.value.id
      lambda_function_arn = lambda_function.value.arn
      events              = lambda_function.value.events
      filter_prefix       = lambda_function.value.filter_prefix
      filter_suffix       = lambda_function.value.filter_suffix
    }
  }

  dynamic "queue" {
    for_each = var.existing_s3_queue_notifications
    content {
      id            = queue.value.id
      queue_arn     = queue.value.arn
      events        = queue.value.events
      filter_prefix = queue.value.filter_prefix
      filter_suffix = queue.value.filter_suffix
    }
  }

  dynamic "topic" {
    for_each = var.existing_s3_topic_notifications
    content {
      id            = topic.value.id
      topic_arn     = topic.value.arn
      events        = topic.value.events
      filter_prefix = topic.value.filter_prefix
      filter_suffix = topic.value.filter_suffix
    }
  }

  lifecycle {
    precondition {
      condition     = var.existing_s3_notifications_reviewed && module.upload_watcher.watcher_permission_id != ""
      error_message = "Review the deployed bucket notification and configure all existing destinations before setting existing_s3_notifications_reviewed to true."
    }
  }
}

