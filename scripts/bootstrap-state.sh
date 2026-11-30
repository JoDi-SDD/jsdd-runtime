#!/usr/bin/env bash
# Create the Terraform state bucket once (spec 007, DEC-39). The gcs backend needs the bucket
# before `terraform init`, so it lives outside Terraform. Safe to run again.
set -euo pipefail

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region gcp.state_bucket   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
BUCKET="gs://$CFG_GCP_STATE_BUCKET"

if gcloud storage buckets describe "$BUCKET" --project="$PROJECT" >/dev/null 2>&1; then
  echo "bucket $BUCKET exists"
else
  gcloud storage buckets create "$BUCKET" --project="$PROJECT" --location="$REGION" \
    --uniform-bucket-level-access --public-access-prevention
fi
# Terraform reads the project (Resource Manager) before it can enable anything itself, and the
# Budget API is called with this project as its quota project. Enabling is free and idempotent.
gcloud services enable cloudresourcemanager.googleapis.com billingbudgets.googleapis.com --project="$PROJECT"
# Versioning keeps old state files, so a bad apply can be recovered.
gcloud storage buckets update "$BUCKET" --project="$PROJECT" --versioning
gcloud storage buckets describe "$BUCKET" --project="$PROJECT" \
  --format='value(name,location,versioning_enabled)'
