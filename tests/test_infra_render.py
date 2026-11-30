"""The Terraform plan, rendered offline (spec 014, AC-2 to AC-4).

scripts/check-infra-render.sh runs Terraform's own tests in infra/tests/ against a mocked Google
provider, with a test configuration passed through scripts/tf.sh as a deploy passes the real
one. Needs terraform and yq on PATH; the first run downloads the Google provider.
"""

import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent


@pytest.mark.parametrize("shape", ["with", "without"], ids=["with_target", "no_target"])
def test_render(shape):
    assert shutil.which("terraform"), "terraform not found: install Terraform (see infra/versions.tf)"
    r = subprocess.run([str(ROOT / "scripts" / "check-infra-render.sh"), shape],
                       capture_output=True, text=True, timeout=300)
    assert r.returncode == 0, r.stdout + r.stderr
    assert "0 failed" in r.stdout, r.stdout
