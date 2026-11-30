#!/usr/bin/env bash
# Build an image in Cloud Build from the current commit (specs 008 and 009, DEC-43), push it to
# Artifact Registry, and write its tag to a tag file in infra/ for the next apply.
#   scripts/cloud-build.sh            the run image      → infra/image.auto.tfvars (image_tag)
#   scripts/cloud-build.sh receiver   the receiver image → infra/receiver-image.auto.tfvars (receiver_image_tag)
# Needs a clean working tree, so every image tag is a commit. config/runtime.yaml is local and
# not committed (DEC-48), so the tag does not name the toolchain the run image was built with.
set -euo pipefail
cd "$(dirname "$0")/.."

. "$(dirname "$0")/lib/config.sh"
cfg_need gcp.project gcp.region   # config/runtime.yaml (spec 013)
PROJECT="$CFG_GCP_PROJECT"
REGION="$CFG_GCP_REGION"
BUILD_SA="projects/$PROJECT/serviceAccounts/sdd-build@$PROJECT.iam.gserviceaccount.com"

target="${1:-run}"
case "$target" in
  run)      context=image    package=run      tfvars=infra/image.auto.tfvars          var=image_tag ;;
  receiver) context=receiver package=receiver tfvars=infra/receiver-image.auto.tfvars var=receiver_image_tag ;;
  *) echo "usage: $0 [run|receiver]" >&2; exit 2 ;;
esac
REPO="$REGION-docker.pkg.dev/$PROJECT/sdd-runtime/$package"

# The run image is built from a rendered copy of image/ that holds the target's toolchain from
# the configuration (spec 014, DEC-49). An incomplete toolchain stops here, before any call.
source_dir="$context"
if [ "$target" = run ]; then
  source_dir="$(mktemp -d)"
  trap 'rm -rf "$source_dir"' EXIT
  scripts/render-image-context.sh "$source_dir"
fi

if [ -n "$(git status --porcelain)" ]; then
  echo "the working tree has changes; commit them first, so the image tag is a commit" >&2
  exit 1
fi
tag="$(git rev-parse --short=12 HEAD)"
image="$REPO:$tag"

start=$(date +%s)
gcloud builds submit "$source_dir" \
  --project="$PROJECT" --region="$REGION" \
  --config="$source_dir/cloudbuild.yaml" --substitutions="_IMAGE=$image" \
  --service-account="$BUILD_SA" \
  --gcs-source-staging-dir="gs://$PROJECT-build-src/source"
echo "build time: $(( $(date +%s) - start )) s"

printf '# Written by scripts/cloud-build.sh: the %s image Terraform deploys (DEC-43).\n%s = "%s"\n' \
  "$package" "$var" "$tag" >"$tfvars"

size=$(gcloud artifacts docker images list "$REPO" --include-tags --format=json |
  jq -r --arg t "$tag" '.[] | select((.tags // []) | index($t)) | .metadata.imageSizeBytes // empty')
[ -n "$size" ] && echo "compressed size: $size bytes ($(( size / 1024 / 1024 )) MiB)"
echo "image: $image"
echo "next: commit $tfvars, then: scripts/tf.sh plan -out=tfplan && scripts/tf.sh apply tfplan"
