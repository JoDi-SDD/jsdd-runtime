# The receiver (specs 009 and 012, DEC-22, DEC-37, DEC-44, DEC-46): a public Cloud Run service that
# the 6-hourly sweep calls with a Google-signed token, and GitHub with a signed push webhook. It starts sdd-run unless an execution is still going.
# It scales to zero, runs at most one instance, and handles one request at a time.

locals {
  # The deterministic URL (SERVICE-PROJECT_NUMBER.REGION.run.app): the receiver needs its own
  # URL as the token audience, so it can't come from the service's own `uri` (a cycle).
  receiver_url   = "https://sdd-receiver-${data.google_project.this.number}.${var.region}.run.app"
  receiver_image = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.run.repository_id}/receiver:${var.receiver_image_tag}"
}

resource "google_service_account" "receiver" {
  account_id   = "sdd-receiver"
  display_name = "sdd-runtime receiver"
  depends_on   = [google_project_service.apis]
}

# DEC-38: the receiver may read the job's executions and start it; nothing else.
resource "google_cloud_run_v2_job_iam_member" "receiver_run" {
  location = google_cloud_run_v2_job.run.location
  name     = google_cloud_run_v2_job.run.name
  role     = "roles/run.jobsExecutor"
  member   = "serviceAccount:${google_service_account.receiver.email}"
}

resource "google_cloud_run_v2_job_iam_member" "receiver_view" {
  location = google_cloud_run_v2_job.run.location
  name     = google_cloud_run_v2_job.run.name
  role     = "roles/run.viewer"
  member   = "serviceAccount:${google_service_account.receiver.email}"
}

# The webhook secret was created outside Terraform by scripts/webhook-secret.sh (DEC-36), so its
# value never reaches the state. DEC-38: only the receiver's account reads it.
data "google_secret_manager_secret" "webhook" {
  secret_id = "github-webhook-secret"
}

resource "google_secret_manager_secret_iam_member" "receiver_webhook" {
  secret_id = data.google_secret_manager_secret.webhook.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.receiver.email}"
}

resource "google_cloud_run_v2_service" "receiver" {
  name                 = "sdd-receiver"
  location             = var.region
  ingress              = "INGRESS_TRAFFIC_ALL"
  invoker_iam_disabled = true # DEC-37: public; the receiver checks every token itself
  deletion_protection  = false

  template {
    service_account                  = google_service_account.receiver.email
    max_instance_request_concurrency = 1
    # Gen2 (spec 009 Deviation): one decision line was lost from stdout under the default
    # environment; gen2 runs a full Linux kernel instead of the gVisor sandbox.
    execution_environment = "EXECUTION_ENVIRONMENT_GEN2"
    timeout               = "60s"

    scaling {
      min_instance_count = 0
      max_instance_count = 1
    }

    containers {
      image = local.receiver_image

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle = true # billed only while handling a request
      }

      env {
        name  = "JOB"
        value = google_cloud_run_v2_job.run.id
      }
      env {
        name  = "AUDIENCE"
        value = local.receiver_url
      }
      env {
        name  = "SWEEP_SA"
        value = google_service_account.scheduler.email
      }
      env {
        name  = "BRANCH"
        value = var.repo_branch
      }
      # DEC-36: pinned; a new value is a new version, a new pin, and an apply.
      env {
        name = "WEBHOOK_SECRET"
        value_source {
          secret_key_ref {
            secret  = data.google_secret_manager_secret.webhook.secret_id
            version = "1"
          }
        }
      }
    }
  }

  # Cloud Run checks secret access when it creates the revision (as for the job's secrets).
  depends_on = [google_secret_manager_secret_iam_member.receiver_webhook]
}
