import os
from pathlib import Path
import subprocess

import pytest


SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "test_infrastructure.sh"


@pytest.mark.parametrize("failure", ["", "init", "test", "python"])
def test_runner(tmp_path, failure):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    log = tmp_path / "commands"
    for command in ("terraform", "uvx"):
        executable = bin_dir / command
        executable.write_text(
            '#!/bin/bash\n'
            'printf "%s\\n" "' + command + ' $*" >> "$RUNNER_LOG"\n'
            'case " ' + command + ' $* " in\n'
            '  *" $RUNNER_FAILURE "*) exit 7 ;;\n'
            'esac\n'
            'exit 0\n'
        )
        executable.chmod(0o755)

    env = os.environ | {
        "PATH": f"{bin_dir}:{os.environ['PATH']}",
        "RUNNER_LOG": str(log),
        "RUNNER_FAILURE": "uvx" if failure == "python" else failure or "never-matches",
    }
    result = subprocess.run([str(SCRIPT)], cwd=tmp_path, env=env, check=False)
    commands = log.read_text().splitlines()

    if failure:
        assert result.returncode != 0
        assert len(commands) == {"init": 1, "test": 2, "python": 9}[failure]
    else:
        assert result.returncode == 0
        assert len(commands) == 9
        for index, module in enumerate(("upload-watcher", "api-gateway", "submit", "datapipeline")):
            assert f"/Infrastructure/modules/{module} init -backend=false" in commands[2 * index]
            assert f"/Infrastructure/modules/{module} test" in commands[2 * index + 1]
        assert commands[-1].startswith("uvx --from pytest pytest ")
        assert "/Infrastructure/tests/test_upload_watcher_wiring.py" in commands[-1]
        assert commands[-1].endswith("/Infrastructure/tests/test_test_runner.py")