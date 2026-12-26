
data "aws_s3_object" "artifact" {
  for_each = {
    normalizer     = var.normalizer_lambda_s3_key
    merge          = var.merge_lambda_s3_key
    pii_calculator = var.pii_calculator_lambda_s3_key
  }
  bucket = var.artifact_bucket_name
  key    = each.value
  lifecycle {
    precondition {
      condition     = var.artifact_versioning_enabled
      error_message = "Enable versioning on the Lambda artifact bucket before publishing ZIPs."
    }
    postcondition {
      condition     = try(trimspace(self.version_id) != "" && self.version_id != "null", false)
      error_message = "Republish the Lambda ZIP after enabling bucket versioning; its current version ID is missing or null."
    }
  }
}