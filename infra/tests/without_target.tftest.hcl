# The plan with no optional section (spec 014, AC-3 and AC-4), run by
# scripts/check-infra-render.sh without. The settings come from tests/fixtures/bare-runtime.yaml
# through scripts/tf.sh.

mock_provider "google" {}

run "job_has_no_sidecar" {
  command = plan

  assert {
    condition     = [for c in google_cloud_run_v2_job.run.template[0].template[0].containers : c.name] == ["run"]
    error_message = "With no database configured the job should have only the run container."
  }

  assert {
    condition     = google_cloud_run_v2_job.run.template[0].template[0].containers[0].depends_on == null
    error_message = "With no database the run container should wait for nothing."
  }

  assert {
    condition = { for e in google_cloud_run_v2_job.run.template[0].template[0].containers[0].env : e.name => e.value if length(e.value_source) == 0 } == {
      REPO_URL       = "https://github.com/other-owner/other-repo.git"
      REPO_BRANCH    = "trunk"
      CLAUDE_MODEL   = "other-model-1"
      MAX_BUDGET_USD = "7.5"
      MAX_TURNS      = "77"
      BOT_NAME       = "other-bot"
      BOT_EMAIL      = "other-bot@example.invalid"
    }
    error_message = "With no database the run container should get exactly the seven plain settings of DEC-41."
  }
}

run "no_build_probe_without_a_command" {
  command = plan

  variables {
    probes = true
  }

  assert {
    condition     = length(google_cloud_run_v2_job.probe_build) == 0
    error_message = "With no build command there should be no build probe, even with probes on."
  }

  assert {
    condition     = length(google_cloud_run_v2_job.probe_sigterm) == 1 && length(google_cloud_run_v2_job.probe_sidecar) == 1
    error_message = "The SIGTERM and sidecar probes need no target and should still be planned."
  }
}
