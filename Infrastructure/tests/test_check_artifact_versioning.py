import importlib.util
import io
import json
import subprocess
from pathlib import Path
from types import SimpleNamespace

import pytest


SCRIPT = Path(__file__).resolve().parents[1] / "scripts/check_artifact_versioning.py"
spec = importlib.util.spec_from_file_location("check_artifact_versioning", SCRIPT)
check_artifact_versioning = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_artifact_versioning)


@pytest.mark.parametrize(
    ("response", "expected"),
    [
        ({"Status": "Enabled"}, "Enabled"),
        ({"Status": "Suspended"}, "Suspended"),
        ({}, "Disabled"),
    ],
)
def test_reports_bucket_versioning(monkeypatch, capsys, response, expected):
    monkeypatch.setattr("sys.stdin", io.StringIO('{"bucket": "artifacts-test"}'))
    calls = []

    def run(*args, **kwargs):
        calls.append((args, kwargs))
        return SimpleNamespace(stdout=json.dumps(response))

    monkeypatch.setattr(check_artifact_versioning.subprocess, "run", run)
    check_artifact_versioning.main()

    output = capsys.readouterr()
    assert json.loads(output.out) == {"status": expected}
    assert output.err == ""
    assert calls == [
        ((["aws", "s3api", "get-bucket-versioning", "--bucket", "artifacts-test", "--region", "us-east-1", "--output", "json"],),
         {"check": True, "capture_output": True, "text": True})
    ]


@pytest.mark.parametrize("failure", ["cli", "malformed"])
def test_reports_cli_or_output_failure(monkeypatch, capsys, failure):
    monkeypatch.setattr("sys.stdin", io.StringIO('{"bucket": "artifacts-test"}'))

    def run(*args, **kwargs):
        if failure == "cli":
            raise subprocess.CalledProcessError(1, args[0])
        return SimpleNamespace(stdout="not json")

    monkeypatch.setattr(check_artifact_versioning.subprocess, "run", run)
    with pytest.raises(SystemExit) as exc:
        check_artifact_versioning.main()

    output = capsys.readouterr()
    assert exc.value.code == 1
    assert output.out == ""
    assert "Cannot read artifact bucket versioning" in output.err