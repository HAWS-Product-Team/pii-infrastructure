from pathlib import Path
import re

import pytest


ROOT = Path(__file__).resolve().parents[1]


def terraform(directory):
    return "\n".join(path.read_text() for path in sorted(directory.glob("*.tf")))


def block(text, kind, name):
    match = re.search(rf'^{kind}\s+"{re.escape(name)}"\s*\{{(.*?)^\}}', text, re.M | re.S)
    assert match, f"Missing {kind} {name}"
    return match.group(1)


def assignment(text, name):
    match = re.search(rf'^\s*{name}\s*=\s*(.*?)\s*$', text, re.M)
    assert match, f"Missing {name}"
    return match.group(1)


@pytest.mark.parametrize("module", ["submit", "check_ticket", "datapipeline", "upload_watcher"])
def test_root_passes_artifact_bucket_without_module_dependency_cycle(module):
    root = terraform(ROOT)
    module_block = block(root, "module", module)
    assert assignment(module_block, "artifact_bucket_name") == '"${var.app_name}-lambdas-${var.environment}"'


@pytest.mark.parametrize("key", ["normalizer_lambda_s3_key", "merge_lambda_s3_key", "pii_calculator_lambda_s3_key"])
def test_datapipeline_artifact_keys_are_root_configurable(key):
    root = terraform(ROOT)
    assert assignment(block(root, "module", "datapipeline"), key) == f"var.{key}"
    assert assignment(block(root, "variable", key), "default") == assignment(
        block(terraform(ROOT / "modules/datapipeline"), "variable", key), "default"
    )


@pytest.mark.parametrize(
    "module, function, key",
    [
        ("submit", "submit", "submit_lambda_s3_key"),
        ("check-ticket", "check_ticket", "check_ticket_lambda_s3_key"),
        ("datapipeline", "normalizer", "normalizer_lambda_s3_key"),
        ("datapipeline", "merge", "merge_lambda_s3_key"),
        ("datapipeline", "pii_calculator", "pii_calculator_lambda_s3_key"),
        ("upload-watcher", "handler", "artifact_key"),
    ],
)
def test_lambda_uses_current_version_of_its_configured_artifact(module, function, key):
    text = terraform(ROOT / "modules" / module)
    function_block = block(text, 'resource "aws_lambda_function"', function)
    assert assignment(function_block, "s3_bucket") == "var.artifact_bucket_name"
    assert assignment(function_block, "s3_key") == f"var.{key}"
    version = assignment(function_block, "s3_object_version")
    lookup = re.fullmatch(r'data\.aws_s3_object\.([\w-]+)(?:\["([\w-]+)"\])?\.version_id', version)
    assert lookup, "Lambda must use the current S3 object version"
    object_block = block(text, 'data "aws_s3_object"', lookup.group(1))
    assert assignment(object_block, "bucket") == "var.artifact_bucket_name"
    if lookup.group(2):
        assert lookup.group(2) == function
        assert assignment(object_block, lookup.group(2)) == f"var.{key}"
        assert assignment(object_block, "key") == "each.value"
    else:
        assert assignment(object_block, "key") == f"var.{key}"


def test_versioning_is_checked_independently_of_planned_resource_state():
    text = terraform(ROOT)
    assert 'data "external" "artifact_versioning"' in text
    assert 'get-bucket-versioning' in (ROOT / 'scripts/check_artifact_versioning.py').read_text()


def test_watcher_handlers_share_one_lookup():
    text = terraform(ROOT / "modules/upload-watcher")
    handler = block(text, 'resource "aws_lambda_function"', "handler")
    assert assignment(handler, "for_each") == "local.handlers"
    for name in ("watcher", "sweeper", "status"):
        assert re.search(rf"^\s*{name}\s*=", text, re.M)
    assert "each." not in assignment(handler, "s3_object_version")


def test_artifact_bucket_is_versioned_and_private():
    text = terraform(ROOT)
    bucket = block(text, 'resource "aws_s3_bucket"', "lambda_artifacts")
    assert assignment(bucket, "bucket") == '"${var.app_name}-lambdas-${var.environment}"'
    for resource, required in [
        ("aws_s3_bucket_versioning", {'status': '"Enabled"'}),
        ("aws_s3_bucket_server_side_encryption_configuration", {'sse_algorithm': '"AES256"'}),
        ("aws_s3_bucket_ownership_controls", {'object_ownership': '"BucketOwnerEnforced"'}),
        ("aws_s3_bucket_public_access_block", {
            'block_public_acls': 'true', 'block_public_policy': 'true',
            'ignore_public_acls': 'true', 'restrict_public_buckets': 'true',
        }),
    ]:
        candidates = re.findall(rf'^resource "{resource}" "[^"]+"\s*\{{(.*?)^\}}', text, re.M | re.S)
        matching = [candidate for candidate in candidates if re.search(
            r'^\s*bucket\s*=\s*aws_s3_bucket\.lambda_artifacts\.(?:id|bucket)\s*$', candidate, re.M
        )]
        assert matching, f"Missing {resource} for artifact bucket"
        for attribute, value in required.items():
            assert assignment(matching[0], attribute) == value


def test_input_bucket_does_not_gain_versioning():
    text = terraform(ROOT / "modules/datapipeline")
    versions = re.findall(r'^resource "aws_s3_bucket_versioning" "[^"]+"\s*\{(.*?)^\}', text, re.M | re.S)
    assert all(not re.search(r'^\s*bucket\s*=\s*aws_s3_bucket\.input\.', item, re.M) for item in versions)