import re
import shutil
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def test_deployment_trigger_does_not_hash_whole_resources():
    main = (ROOT / "modules/api-gateway/main.tf").read_text()
    deployment = main.split('resource "aws_api_gateway_deployment" "pii_api_deployment" {', 1)[1]
    trigger = deployment.split("triggers = {", 1)[1].split("\n  }", 1)[0]
    whole_resources = re.findall(r"\baws_[a-z0-9_]+\.[a-z0-9_]+\s*[,\]\)}]", trigger)
    assert not whole_resources, f"Hash explicit deployment inputs, not whole resources: {whole_resources}"


def test_redeployment_trigger_behavior():
    module = ROOT / "modules/api-gateway"
    with tempfile.TemporaryDirectory(dir=ROOT / "tests", prefix="terraform-redeployment-") as temp:
        work = Path(temp)
        for source in module.glob("*.tf"):
            shutil.copy2(source, work / source.name)
        shutil.copy2(module / ".terraform.lock.hcl", work / ".terraform.lock.hcl")
        (work / "test_output.tf").write_text(
            'output "test_redeployment_trigger" {\n'
            '  value = aws_api_gateway_deployment.pii_api_deployment.triggers.redeployment\n'
            '}\n'
        )
        tests = work / "tests"
        tests.mkdir()
        shutil.copy2(ROOT / "tests/fixtures/redeployment.hcl", tests / "redeployment.tftest.hcl")
        init = subprocess.run(
            ["terraform", "init", "-backend=false", "-input=false", "-no-color"],
            cwd=work, capture_output=True, text=True, timeout=120,
        )
        assert init.returncode == 0, init.stdout + init.stderr
        result = subprocess.run(
            ["terraform", "test", "-no-color"],
            cwd=work, capture_output=True, text=True, timeout=120,
        )
        assert result.returncode == 0, result.stdout + result.stderr