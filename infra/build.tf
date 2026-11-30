# Cloud Build runs as its own service account (DEC-43): it reads the uploaded source from its
# own bucket, pushes to the run repository, and writes build logs. Nothing else.
resource "google_service_account" "build" {
  account_id   = "sdd-build"
  display_name = "sdd-runtime image builds"
  depends_on   = [google_project_service.apis]
}

resource "google_storage_bucket" "build_src" {
  name                        = "${var.project_id}-build-src"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true

  lifecycle_rule {
    condition {
      age = 7
    }
    action {
      type = "Delete"
    }
  }
}

resource "google_storage_bucket_iam_member" "build_src_reader" {
  bucket = google_storage_bucket.build_src.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.build.email}"
}

resource "google_artifact_registry_repository_iam_member" "build_writer" {
  location   = google_artifact_registry_repository.run.location
  repository = google_artifact_registry_repository.run.name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.build.email}"
}

resource "google_project_iam_member" "build_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.build.email}"
}
