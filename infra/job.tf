# The run (spec 008): one Cloud Run job execution per run, started by the receiver (spec 009).
# Shape per DEC-35 (2 vCPU / 8 GiB, in the configured region), DEC-28 (0 retries), DEC-30 (8 h timeout),
# DEC-40 (the test database sidecar, when one is configured: DEC-49), DEC-41 (settings), DEC-36 (secrets pinned), DEC-44 (the sweep calls the receiver), DEC-47 (every 6 hours; the name sdd-run-hourly is kept).

locals {
  run_image = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.run.repository_id}/run:${var.image_tag}"

  # The target's test database (DEC-40), from the configuration (spec 014, DEC-49): one sidecar
  # when it is set, none otherwise. A fresh database every execution.
  db = var.database == null ? [] : [var.database]

  # DEC-41: the run's plain settings, from config/runtime.yaml (spec 013). The two tokens come
  # from Secret Manager below.
  repo_url = "https://github.com/${var.repo}.git"
  run_env = merge({
    REPO_URL       = local.repo_url
    REPO_BRANCH    = var.repo_branch
    CLAUDE_MODEL   = var.claude_model   # DEC-33
    MAX_BUDGET_USD = var.max_budget_usd # DEC-20
    MAX_TURNS      = var.max_turns      # DEC-20
    BOT_NAME       = var.bot_name       # DEC-17
    BOT_EMAIL      = var.bot_email
  }, try(var.database.env, {})) # what the target's database section gives the run

  # DEC-36: pinned secret versions; a new value is a new version, a new pin, and an apply.
  run_secrets = {
    CLAUDE_CODE_OAUTH_TOKEN = { secret = data.google_secret_manager_secret.claude.secret_id, version = "1" }
    GH_TOKEN                = { secret = data.google_secret_manager_secret.github.secret_id, version = "1" }
  }
}

# The secrets were created outside Terraform (spike 004), so their values never reach the state.
data "google_secret_manager_secret" "claude" {
  secret_id = "claude-oauth-token"
}

data "google_secret_manager_secret" "github" {
  secret_id = "github-token"
}

resource "google_service_account" "job" {
  account_id   = "sdd-run-job"
  display_name = "sdd-runtime run job"
  depends_on   = [google_project_service.apis]
}

resource "google_service_account" "scheduler" {
  account_id   = "sdd-scheduler"
  display_name = "sdd-runtime hourly start"
  depends_on   = [google_project_service.apis]
}

# DEC-38: the job's account reads only its two secrets.
resource "google_secret_manager_secret_iam_member" "job_claude" {
  secret_id = data.google_secret_manager_secret.claude.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.job.email}"
}

resource "google_secret_manager_secret_iam_member" "job_github" {
  secret_id = data.google_secret_manager_secret.github.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.job.email}"
}

resource "google_cloud_run_v2_job" "run" {
  name                = "sdd-run"
  location            = var.region
  deletion_protection = false

  template {
    task_count = 1

    template {
      service_account = google_service_account.job.email
      max_retries     = 0        # DEC-28
      timeout         = "28800s" # DEC-30: 8 h, 2 × wall_time_hours

      containers {
        name       = "run"
        image      = local.run_image
        depends_on = var.database == null ? null : ["db"] # start once the database accepts connections

        resources {
          limits = {
            cpu    = "2"
            memory = "8Gi"
          }
        }

        dynamic "env" {
          for_each = local.run_env
          content {
            name  = env.key
            value = env.value
          }
        }

        dynamic "env" {
          for_each = local.run_secrets
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value.secret
                version = env.value.version
              }
            }
          }
        }
      }

      dynamic "containers" {
        for_each = local.db
        content {
          name  = "db"
          image = containers.value.image

          resources {
            limits = {
              cpu    = "1"
              memory = "1Gi"
            }
          }

          # The PostgreSQL image's own settings (DEC-49).
          env {
            name  = "POSTGRES_DB"
            value = containers.value.name
          }
          env {
            name  = "POSTGRES_USER"
            value = containers.value.user
          }
          env {
            name  = "POSTGRES_PASSWORD"
            value = containers.value.password
          }

          startup_probe {
            tcp_socket {
              port = containers.value.port
            }
            period_seconds    = 2
            timeout_seconds   = 1
            failure_threshold = 30
          }
        }
      }
    }
  }

  # Cloud Run checks secret access when the job is created.
  depends_on = [
    google_secret_manager_secret_iam_member.job_claude,
    google_secret_manager_secret_iam_member.job_github,
  ]
}

resource "google_cloud_scheduler_job" "hourly" {
  name             = "sdd-run-hourly"
  region           = var.region
  description      = "Calls the receiver every 6 hours, which starts sdd-run unless a run is going (FR-RUN-01b, FR-RUN-05, DEC-47)"
  schedule         = "0 */6 * * *"
  time_zone        = "Etc/UTC"
  attempt_deadline = "180s"

  # No retry_config: retry_count 0 (no retries) is the API's default, and an explicit block
  # shows as a change on every plan because the API does not store it.

  # Spec 009 (DEC-22, DEC-44): the sweep goes through the receiver, which does the overlap
  # check. sdd-scheduler holds no role; it only signs the token the receiver checks.
  http_target {
    http_method = "POST"
    uri         = "${local.receiver_url}/sweep"

    oidc_token {
      service_account_email = google_service_account.scheduler.email
      audience              = local.receiver_url
    }
  }

  depends_on = [google_cloud_run_v2_service.receiver]
}
