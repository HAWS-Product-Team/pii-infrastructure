mock_provider "aws" {
  mock_data "aws_s3_object" {
    defaults = { version_id = "v1" }
  }
}

variables {
  artifact_bucket_name        = "artifacts"
  artifact_versioning_enabled = true
  uploads_bucket_name         = "test-uploads"
  uploads_bucket_arn          = "arn:aws:s3:::test-uploads"
}

run "default_deadline" {
  command = plan

  assert {
    condition     = aws_lambda_function.submit.environment[0].variables["UPLOAD_DEADLINE_SECONDS"] == "3600"
    error_message = "The default upload deadline must be passed to Submit."
  }
}

run "custom_deadline" {
  command = plan

  variables {
    presigned_expiry_seconds = 60
    upload_deadline_seconds  = 120
    ticket_ttl_seconds       = 300
  }

  assert {
    condition     = aws_lambda_function.submit.environment[0].variables["UPLOAD_DEADLINE_SECONDS"] == "120"
    error_message = "The configured upload deadline must be passed to Submit."
  }
}

run "deadline_at_presigned_expiry" {
  command = plan

  variables {
    upload_deadline_seconds = 900
  }

  expect_failures = [aws_lambda_function.submit]
}

run "deadline_at_ticket_ttl" {
  command = plan

  variables {
    upload_deadline_seconds = 86400
  }

  expect_failures = [aws_lambda_function.submit]
}

run "deadline_below_presigned_expiry" {
  command = plan

  variables {
    upload_deadline_seconds = 899
  }

  expect_failures = [aws_lambda_function.submit]
}

run "deadline_above_ticket_ttl" {
  command = plan

  variables {
    upload_deadline_seconds = 86401
  }

  expect_failures = [aws_lambda_function.submit]
}