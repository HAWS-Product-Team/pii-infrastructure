mock_provider "aws" {}

variables {
  app_name                    = "pii"
  environment                 = "dev"
  artifact_bucket_name        = "pii-lambdas-dev"
  artifact_versioning_enabled = true
  uploads_bucket_name         = "uploads"
  uploads_bucket_arn          = "arn:aws:s3:::uploads"
  output_bucket_name          = "outputs"
  tickets_table_name          = "tickets"
  tickets_table_arn           = "arn:aws:dynamodb:us-east-1:123456789012:table/tickets"
  state_machine_arn           = "arn:aws:states:us-east-1:123456789012:stateMachine:test"
  source_account_id           = "123456789012"
}

run "version_a_shared_by_handlers" {
  command = plan
  override_data {
    target = data.aws_s3_object.artifact
    values = { version_id = "version-a" }
  }
  assert {
    condition     = alltrue([for f in aws_lambda_function.handler : f.s3_object_version == "version-a"])
    error_message = "Every watcher handler must use the current shared ZIP version."
  }
}

run "version_b_shared_by_handlers" {
  command = plan
  override_data {
    target = data.aws_s3_object.artifact
    values = { version_id = "version-b" }
  }
  assert {
    condition     = alltrue([for f in aws_lambda_function.handler : f.s3_object_version == "version-b"])
    error_message = "Every watcher handler must follow the new ZIP version."
  }
}

run "reject_null_version" {
  command = plan
  override_data {
    target = data.aws_s3_object.artifact
    values = { version_id = "null" }
  }
  expect_failures = [data.aws_s3_object.artifact]
}

run "reject_suspended_versioning" {
  command = plan
  variables {
    artifact_versioning_enabled = false
  }
  expect_failures = [data.aws_s3_object.artifact]
}