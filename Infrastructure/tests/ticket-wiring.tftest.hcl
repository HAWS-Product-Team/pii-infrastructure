mock_provider "aws" {
  mock_data "aws_s3_object" {
    defaults = { version_id = "v1" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
}

mock_provider "external" {
  mock_data "external" {
    defaults = { result = { status = "Enabled" } }
  }
}

mock_provider "aws" {
  alias = "use1"

  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b"] }
  }
}

variables {
  amplify_github_token                 = "test-token"
  frontend_origin                      = "https://example.com"
  uploads_retention_days               = 8
  uploads_max_processing_recovery_days = 7
  existing_s3_notifications_reviewed   = true
}

run "ticket_wiring" {
  command = plan

  override_resource {
    target          = aws_vpc.main
    values          = { id = "vpc-test" }
    override_during = plan
  }

  assert {
    condition     = module.submit.tickets_table_name != ""
    error_message = "The pipeline must share Submit's ticket table."
  }
}