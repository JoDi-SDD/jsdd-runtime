# Docker images for the run (spec 008 R2, DEC-39): keeps the 3 most recent versions of each
# package and deletes the rest. A keep policy wins over a delete policy.
resource "google_artifact_registry_repository" "run" {
  location               = var.region
  repository_id          = "sdd-runtime"
  format                 = "DOCKER"
  description            = "sdd-runtime run images"
  cleanup_policy_dry_run = false

  cleanup_policies {
    id     = "delete-all"
    action = "DELETE"
    condition {
      tag_state = "ANY"
    }
  }

  cleanup_policies {
    id     = "keep-last-3"
    action = "KEEP"
    most_recent_versions {
      keep_count = 3
    }
  }

  depends_on = [google_project_service.apis]
}
