from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def test_watcher_reuses_existing_resources():
    main = (ROOT / "main.tf").read_text()
    assert 'module "upload_watcher"' in main
    assert 'source = "./modules/upload-watcher"' in main
    assert "module.datapipeline.input_bucket_arn" in main
    assert "module.datapipeline.state_machine_arn" in main
    assert "module.submit.tickets_table_arn" in main


def test_notification_is_scoped_and_waits_for_permission():
    main = (ROOT / "main.tf").read_text()
    assert 'resource "aws_s3_bucket_notification" "upload_watcher"' in main
    assert 'filter_prefix       = "uploads/"' in main
    assert 'events              = ["s3:ObjectCreated:*"]' in main
    assert "module.upload_watcher.watcher_permission_id" in main


def test_artifact_version_is_configurable():
    variables = (ROOT / "variables.tf").read_text()
    assert 'variable "upload_watcher_s3_key"' in variables
    assert 'variable "upload_watcher_s3_object_version"' in variables


def test_artifact_version_defaults_to_null():
    variables = (ROOT / "variables.tf").read_text()
    version = variables.split('variable "upload_watcher_s3_object_version" {', 1)[1].split("}", 1)[0]
    assert any(line.strip().split() == ["default", "=", "null"] for line in version.splitlines())


def test_pipeline_output_bucket_is_supplied_to_async_handlers():
    main = (ROOT / "main.tf").read_text()
    variables = (ROOT / "modules/upload-watcher/variables.tf").read_text()
    watcher = (ROOT / "modules/upload-watcher/main.tf").read_text()
    assert "output_bucket_name      = module.datapipeline.output_bucket_name" in main
    assert 'variable "output_bucket_name"' in variables
    assert "OUTPUT_BUCKET_NAME  = var.output_bucket_name" in watcher
    assert 'each.key == "status" ? {} : {' in watcher


def test_notification_requires_review_and_permission_without_contract_blocker():
    main = (ROOT / "main.tf").read_text()
    assert "var.existing_s3_notifications_reviewed && false" not in main
    assert "pipeline input contract is not implemented" not in main
    assert 'var.existing_s3_notifications_reviewed && module.upload_watcher.watcher_permission_id != ""' in main
    assert "Review the deployed bucket notification" in main