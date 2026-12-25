#!/bin/bash
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

(
    test_dir="$(mktemp -d "$root_dir/Infrastructure/.terraform-modules-test.XXXXXX")"
    trap 'rm -rf "$test_dir"' EXIT
    unset TF_DATA_DIR
    for module in upload-watcher api-gateway submit datapipeline; do
        module_dir="$test_dir/modules/$module"
        mkdir -p "$module_dir"
        cp "$root_dir/Infrastructure/modules/$module/"*.tf "$module_dir/"
        cp -R "$root_dir/Infrastructure/modules/$module/tests" "$module_dir/"
        cp "$root_dir/Infrastructure/.terraform.lock.hcl" "$module_dir/"
        terraform -chdir="$module_dir" init -backend=false -lockfile=readonly
        terraform -chdir="$module_dir" test
    done
)

(
    TF_DATA_DIR="$(mktemp -d "$root_dir/Infrastructure/.terraform-test.XXXXXX")"
    export TF_DATA_DIR
    trap 'rm -rf "$TF_DATA_DIR"' EXIT
    terraform -chdir="$root_dir/Infrastructure" init -backend=false
    terraform -chdir="$root_dir/Infrastructure" test
)

uvx --from pytest pytest "$root_dir/Infrastructure/tests"
terraform fmt -check -recursive "$root_dir/Infrastructure"