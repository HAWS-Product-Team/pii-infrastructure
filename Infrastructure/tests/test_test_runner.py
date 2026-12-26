import os
from pathlib import Path
import subprocess

import pytest


SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "run_infrastructure_unit_tests.sh"


@pytest.mark.parametrize("failure", ["", "init", "test", "python", "fmt"])
def test_runner(tmp_path, failure):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    log = tmp_path / "commands"
    for command in ("terraform", "uvx"):
        executable = bin_dir / command
        executable.write_text(
            '#!/bin/bash\n'
            'printf "%s\\n" "' + command + ' $*" >> "$RUNNER_LOG"\n'
            'if [ -n "${TF_DATA_DIR:-}" ]; then printf "%s\\n" "$TF_DATA_DIR" >> "$RUNNER_DATA_LOG"; fi\n'
            'case "' + command + ':$1:$2" in\n'
            '  terraform:-chdir=*/modules/*:init)\n'
            '    dir="${1#-chdir=}"\n'
            '    cmp -s "$dir/.terraform.lock.hcl" "$ROOT_LOCK" || exit 8\n'
            '    [ -d "$dir/tests" ] || exit 9 ;;\n'
            'esac\n'
            'case " ' + command + ' $* " in\n'
            '  *" $RUNNER_FAILURE "*) exit 7 ;;\n'
            'esac\n'
            'exit 0\n'
        )
        executable.chmod(0o755)

    env = os.environ | {
        "PATH": f"{bin_dir}:{os.environ['PATH']}",
        "RUNNER_LOG": str(log),
        "RUNNER_DATA_LOG": str(tmp_path / "data-log"),
        "ROOT_LOCK": str(SCRIPT.parents[1] / "Infrastructure" / ".terraform.lock.hcl"),
        "RUNNER_FAILURE": "uvx" if failure == "python" else failure or "never-matches",
    }
    result = subprocess.run([str(SCRIPT)], cwd=tmp_path, env=env, check=False)
    commands = log.read_text().splitlines()

    if failure:
        assert result.returncode != 0
        assert len(commands) == {"init": 1, "test": 2, "python": 11, "fmt": 12}[failure]
    else:
        assert result.returncode == 0
        assert len(commands) == 12
        for index, module in enumerate(("upload-watcher", "api-gateway", "submit", "datapipeline")):
            assert f"/modules/{module} init -backend=false" in commands[2 * index]
            assert "-lockfile=readonly" not in commands[2 * index]
            assert f"/modules/{module} test" in commands[2 * index + 1]
        assert commands[8].endswith("/Infrastructure init -backend=false")
        assert commands[9].endswith("/Infrastructure test")
        data_dirs = (tmp_path / "data-log").read_text().splitlines()
        assert len(data_dirs) == 2 and data_dirs[0] == data_dirs[1]
        assert not Path(data_dirs[0]).exists()
        assert commands[10].startswith("uvx --from pytest pytest ")
        assert commands[10].endswith("/Infrastructure/tests")
        assert commands[11].endswith("fmt -check -recursive " + str(SCRIPT.parents[1] / "Infrastructure"))