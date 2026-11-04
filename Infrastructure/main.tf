terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
  required_version = ">= 1.0"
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
}

module "check_ticket" {
  source = "./modules/check-ticket"

  app_name                   = var.app_name
  environment                = var.environment
  uploads_bucket_name        = module.datapipeline.input_bucket_name
  check_ticket_lambda_s3_key = var.check_ticket_lambda_s3_key
  tickets_table_name         = module.submit.tickets_table_name
  tickets_table_arn          = module.submit.tickets_table_arn
  lambda_log_retention_days  = 3
}

module "submit" {
  source = "./modules/submit"

  app_name             = var.app_name
  environment          = var.environment
  uploads_bucket_name  = module.datapipeline.input_bucket_name
  uploads_bucket_arn   = module.datapipeline.input_bucket_arn
  submit_lambda_s3_key = var.submit_lambda_s3_key
}

module "datapipeline" {
  source = "./modules/datapipeline"

  environment = var.environment
  app_name    = var.app_name
  aws_region  = var.aws_region

  existing_vpc_id = aws_vpc.main.id

  existing_subnet_ids = [
    aws_subnet.public_a.id,
    aws_subnet.public_b.id
  ]
}

