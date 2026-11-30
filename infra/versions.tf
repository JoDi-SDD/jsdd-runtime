terraform {
  required_version = "~> 1.17"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.10"
    }
  }

  # The bucket (gcp.state_bucket) is created by scripts/bootstrap-state.sh before `terraform init`
  # (spec 007); scripts/tf.sh passes it to init as -backend-config (spec 013).
  backend "gcs" {
    prefix = "infra"
  }
}
