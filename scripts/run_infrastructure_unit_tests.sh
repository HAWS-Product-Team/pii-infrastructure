#!/bin/bash
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

for module in upload-watcher api-gateway submit datapipeline; do
    terraform -chdir="$root_dir/Infrastructure/modules/$module" init -backend=false
    terraform -chdir="$root_dir/Infrastructure/modules/$module" test
done

uvx --from pytest pytest "$root_dir/Infrastructure/tests/test_upload_watcher_wiring.py" "$root_dir/Infrastructure/tests/test_test_runner.py"