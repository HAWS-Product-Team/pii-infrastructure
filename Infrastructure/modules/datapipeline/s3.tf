# Todo: move environment name after app name in these s3 buckets
resource "aws_s3_bucket" "input" {
  bucket = "${var.app_name}-data-pipeline-input-${var.environment}"

  tags = {
    Name        = "${var.app_name}-data-pipeline-input-${var.environment}"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "input" {
  bucket = aws_s3_bucket.input.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "input" {
  bucket = aws_s3_bucket.input.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "input" {
  bucket = aws_s3_bucket.input.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_cors_configuration" "input_uploads" {
  bucket = aws_s3_bucket.input.id

  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["PUT"]
    allowed_origins = var.cors_allowed_origins
    expose_headers  = ["ETag"]
    max_age_seconds = 3600
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "input" {
  bucket = aws_s3_bucket.input.id

  rule {
    id     = "input-retention"
    status = "Enabled"

    filter {
      prefix = var.input_key_prefix
    }

    expiration {
      days = var.input_retention_days
    }
  }

  dynamic "rule" {
    for_each = var.uploads_retention_days == null ? [] : [var.uploads_retention_days]
    content {
      id     = "uploads-retention"
      status = "Enabled"

      filter {
        prefix = "uploads/"
      }

      expiration {
        days = rule.value
      }
    }
  }

  lifecycle {
    precondition {
      condition = var.uploads_retention_days == null && var.uploads_max_processing_recovery_days == null ? true : (
        var.uploads_retention_days == null || var.uploads_max_processing_recovery_days == null ? false : (
          var.uploads_retention_days > var.uploads_max_processing_recovery_days &&
          var.uploads_retention_days == floor(var.uploads_retention_days) &&
          var.uploads_max_processing_recovery_days > 0 &&
          !startswith("uploads/", var.input_key_prefix) && !startswith(var.input_key_prefix, "uploads/")
        )
      )
      error_message = "Set a whole-day upload retention greater than the positive processing and recovery bound, and use a non-overlapping input prefix."
    }
  }
}

resource "aws_s3_bucket" "output" {
  bucket = "${var.app_name}-data-pipeline-output-${var.environment}"

  tags = {
    Name        = "${var.app_name}-data-pipeline-output-${var.environment}"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "output" {
  bucket = aws_s3_bucket.output.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "output" {
  bucket = aws_s3_bucket.output.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "output" {
  bucket = aws_s3_bucket.output.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "output" {
  count  = var.output_retention_days != null ? 1 : 0
  bucket = aws_s3_bucket.output.id

  rule {
    id     = "output-retention"
    status = "Enabled"

    filter {
      prefix = var.output_key_prefix
    }

    expiration {
      days = var.output_retention_days
    }
  }
}
