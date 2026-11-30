# The plan with every optional section set (spec 014, AC-2 and AC-4), run by
# scripts/check-infra-render.sh with. The settings come from tests/fixtures/other-runtime.yaml
# through scripts/tf.sh; the values asserted here are that file's.

mock_provider "google" {}

run "job_has_the_configured_sidecar" {
  command = plan

  assert {
    condition     = [for c in google_cloud_run_v2_job.run.template[0].template[0].containers : c.name] == ["run", "db"]
    error_message = "The job should have the run container and one db sidecar."
  }

  assert {
    condition     = google_cloud_run_v2_job.run.template[0].template[0].containers[0].depends_on == tolist(["db"])
    error_message = "The run container should start only once the database accepts connections."
  }

  assert {
    condition     = google_cloud_run_v2_job.run.template[0].template[0].containers[1].image == "otherdb:9"
    error_message = "The sidecar should run the configured image."
  }

  assert {
    condition = { for e in google_cloud_run_v2_job.run.template[0].template[0].containers[1].env : e.name => e.value } == {
      POSTGRES_DB       = "otherdb"
      POSTGRES_USER     = "otheruser"
      POSTGRES_PASSWORD = "otherpass"
    }
    error_message = "The sidecar should get the configured database name, user, and password."
  }

  assert {
    condition     = google_cloud_run_v2_job.run.template[0].template[0].containers[1].startup_probe[0].tcp_socket[0].port == 6543
    error_message = "The startup probe should be on the configured database port."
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
      OTHER_DB_URL   = "otherdb://localhost:6543/otherdb"
      OTHER_DB_USER  = "otheruser"
    }
    error_message = "The run container's plain settings should be the seven of DEC-41 plus exactly the configured database settings."
  }

  assert {
    condition     = sort([for e in google_cloud_run_v2_job.run.template[0].template[0].containers[0].env : e.name if length(e.value_source) > 0]) == tolist(["CLAUDE_CODE_OAUTH_TOKEN", "GH_TOKEN"])
    error_message = "The two tokens should still come from secrets."
  }
}

run "no_build_probe_while_probes_are_off" {
  command = plan

  assert {
    condition     = length(google_cloud_run_v2_job.probe_build) == 0 && length(google_cloud_run_v2_job.probe_sigterm) == 0
    error_message = "Probe jobs should exist only with probes = true."
  }
}

run "build_probe_runs_the_configured_command" {
  command = plan

  variables {
    probes = true
  }

  assert {
    condition     = length(google_cloud_run_v2_job.probe_build) == 1 && google_cloud_run_v2_job.probe_build[0].name == "sdd-probe-build"
    error_message = "With probes on and a build command there should be one sdd-probe-build job."
  }

  assert {
    condition     = [for c in google_cloud_run_v2_job.probe_build[0].template[0].template[0].containers : c.name] == ["run", "db"]
    error_message = "The build probe should run next to the configured database."
  }

  assert {
    condition = { for e in google_cloud_run_v2_job.probe_build[0].template[0].template[0].containers[0].env : e.name => e.value if length(e.value_source) == 0 } == {
      BUILD_COMMAND = "make other-check"
      OTHER_DB_URL  = "otherdb://localhost:6543/otherdb"
      OTHER_DB_USER = "otheruser"
    }
    error_message = "The build probe should get the configured command and database settings."
  }

  assert {
    condition     = strcontains(google_cloud_run_v2_job.probe_build[0].template[0].template[0].containers[0].command[2], "git clone --quiet --branch trunk https://github.com/other-owner/other-repo.git ")
    error_message = "The build probe should clone the configured repository and branch."
  }

  assert {
    condition     = !strcontains(google_cloud_run_v2_job.probe_build[0].template[0].template[0].containers[0].command[2], "make other-check")
    error_message = "The command should reach the probe as BUILD_COMMAND, not written into its script."
  }

  assert {
    condition     = google_cloud_run_v2_job.probe_build[0].template[0].template[0].containers[1].image == "otherdb:9"
    error_message = "The build probe's sidecar should be the configured database."
  }

  assert {
    condition     = length(google_cloud_run_v2_job.probe_sigterm) == 1 && length(google_cloud_run_v2_job.probe_sidecar) == 1
    error_message = "The SIGTERM and sidecar probes should still be planned."
  }
}

run "database_without_a_build_command" {
  command = plan

  variables {
    probes        = true
    build_command = ""
  }

  assert {
    condition     = length(google_cloud_run_v2_job.probe_build) == 0
    error_message = "With no build command there should be no build probe."
  }

  assert {
    condition     = length(google_cloud_run_v2_job.run.template[0].template[0].containers) == 2
    error_message = "The job should keep its sidecar."
  }
}

run "build_command_without_a_database" {
  command = plan

  variables {
    probes   = true
    database = null
  }

  assert {
    condition     = [for c in google_cloud_run_v2_job.probe_build[0].template[0].template[0].containers : c.name] == ["run"]
    error_message = "With no database the build probe should run the command alone."
  }

  assert {
    condition     = google_cloud_run_v2_job.probe_build[0].template[0].template[0].containers[0].depends_on == null
    error_message = "With no database the build probe should wait for nothing."
  }
}
