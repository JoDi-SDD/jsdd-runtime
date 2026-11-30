#!/usr/bin/env bash
# Render the Terraform plan offline and check its shape (spec 014, AC-2 to AC-4): Terraform's own
# test command against a mocked Google provider, with the settings of a test configuration
# passed the way a deploy passes them, through scripts/tf.sh. No GCP, no state, no login.
#   scripts/check-infra-render.sh with      every optional section set  (tests/fixtures/other-runtime.yaml)
#   scripts/check-infra-render.sh without   none of them                (tests/fixtures/bare-runtime.yaml)
# The first run downloads the Google provider into infra/.terraform-test (git-ignored, apart
# from the real infra/.terraform).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
case "${1:-}" in
  with)    config="$root/tests/fixtures/other-runtime.yaml" file=with_target ;;
  without) config="$root/tests/fixtures/bare-runtime.yaml"  file=without_target ;;
  *) echo "usage: $0 with|without" >&2; exit 2 ;;
esac
command -v terraform >/dev/null || { echo "terraform not found: install Terraform (see infra/versions.tf for the version)" >&2; exit 1; }

export TF_DATA_DIR="$root/infra/.terraform-test"
# The one Terraform call outside scripts/tf.sh: it takes no setting and reaches no backend
# (tf.sh init would set up the real one).
terraform -chdir="$root/infra" init -backend=false -input=false >/dev/null

SDD_CONFIG="$config" GOOGLE_OAUTH_ACCESS_TOKEN=offline "$root/scripts/tf.sh" test -filter="tests/$file.tftest.hcl"
