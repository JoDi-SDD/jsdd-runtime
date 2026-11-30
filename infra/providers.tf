provider "google" {
  project = var.project_id
  region  = var.region

  # With user credentials (gcloud auth application-default login), the Budget API needs a
  # quota project, or it returns 403 (spec 007, plan decision 4).
  billing_project       = var.project_id
  user_project_override = true
}
