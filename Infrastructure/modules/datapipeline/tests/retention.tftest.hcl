mock_provider "aws" {
  mock_data "aws_s3_object" {
    defaults = { version_id = "v1" }
  }
}

variables {
  artifact_bucket_name        = "artifacts"
  artifact_versioning_enabled = true
  app_name                    = "pii"
  environment                 = "test"
  aws_region                  = "us-east-1"
  existing_vpc_id             = "vpc-test"
  existing_subnet_ids         = ["subnet-a", "subnet-b"]
  tickets_table_name          = "tickets-test"
  tickets_table_arn           = "arn:aws:dynamodb:us-east-1:123456789012:table/tickets-test"
}

run "legacy_defaults" {
  command = plan
  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.input.rule) == 1
    error_message = "Existing callers must not gain an unconfirmed upload expiration."
  }
}

run "safe_configuration" {
  command = plan
  variables {
    uploads_retention_days               = 8
    uploads_max_processing_recovery_days = 7
  }

  assert {
    condition = alltrue([
      aws_sfn_state_machine.data_pipeline.type == "STANDARD",
      aws_sfn_state_machine.data_pipeline.logging_configuration[0].include_execution_data == false,
      anytrue([for rule in aws_s3_bucket_lifecycle_configuration.input.rule : rule.id == "uploads-retention" && rule.filter[0].prefix == "uploads/" && rule.expiration[0].days == 8]),
      anytrue([for rule in aws_s3_bucket_lifecycle_configuration.input.rule : rule.id == "input-retention" && rule.filter[0].prefix == "input/"]),
    ])
    error_message = "Pipeline logging or lifecycle configuration is unsafe."
  }
}

run "reject_short_retention" {
  command = plan
  variables {
    uploads_retention_days               = 7
    uploads_max_processing_recovery_days = 7
  }
  expect_failures = [aws_s3_bucket_lifecycle_configuration.input]
}

run "reject_overlapping_prefix" {
  command = plan
  variables {
    input_key_prefix                     = "upload"
    uploads_retention_days               = 8
    uploads_max_processing_recovery_days = 7
  }
  expect_failures = [aws_s3_bucket_lifecycle_configuration.input]
}

run "reject_missing_bound" {
  command = plan
  variables {
    uploads_retention_days = 8
  }
  expect_failures = [aws_s3_bucket_lifecycle_configuration.input]
}