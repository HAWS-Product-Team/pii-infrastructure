resource "aws_s3_bucket" "lambda_artifacts" {
  bucket = "${var.app_name}-lambdas-${var.environment}"

  tags = {
    Name        = "${var.app_name}-lambdas-${var.environment}"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

data "external" "artifact_versioning" {
  program = ["python3", "${path.module}/scripts/check_artifact_versioning.py"]
  query = {
    bucket = "${var.app_name}-lambdas-${var.environment}"
  }
}

resource "aws_s3_bucket_versioning" "lambda_artifacts" {
  bucket = aws_s3_bucket.lambda_artifacts.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_public_access_block" "lambda_artifacts" {
  bucket                  = aws_s3_bucket.lambda_artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "lambda_artifacts" {
  bucket = aws_s3_bucket.lambda_artifacts.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "lambda_artifacts" {
  bucket = aws_s3_bucket.lambda_artifacts.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}