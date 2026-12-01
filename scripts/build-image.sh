#!/usr/bin/env bash
# Builds a runner image in the cloud with ACR Tasks (no local Docker needed).
#
#   scripts/build-image.sh                 base image (runner/Dockerfile) as $IMAGE_REPOSITORY:$IMAGE_TAG
#   scripts/build-image.sh <image-dir>     custom image from an image definition (image.yaml + image.lock.json),
#                                          e.g. examples/images/chromium; tagged <runner>-<content-hash> and latest
#
# Extra tool directories for custom images: BUILDER_TOOLS=dir1,dir2 (see docs/custom-images.md).
source "$(dirname "$0")/lib.sh"
require az
load_config
require_vars ACR_NAME

if [[ $# -ge 1 ]]; then
  require go
  log "Building custom image from $1 in $ACR_NAME"
  go -C "$REPO_ROOT/builder" build -o "$REPO_ROOT/build/builder" .
  tag=$("$REPO_ROOT/build/builder" build -template "$REPO_ROOT" -o "$REPO_ROOT/build/context" -acr "$ACR_NAME" "$1" | tail -1)
  info "Image tag: $tag  (set IMAGE_REPOSITORY / IMAGE_TAG to deploy it)"
  exit 0
fi

require_vars IMAGE_REPOSITORY IMAGE_TAG
log "Building $IMAGE_REPOSITORY:$IMAGE_TAG in $ACR_NAME"
az acr build \
  --registry "$ACR_NAME" \
  --image "$IMAGE_REPOSITORY:$IMAGE_TAG" \
  --image "$IMAGE_REPOSITORY:latest" \
  --platform linux/amd64 \
  --file "$REPO_ROOT/runner/Dockerfile" \
  "$REPO_ROOT/runner"
info "Image: $(az acr show -n "$ACR_NAME" --query loginServer -o tsv)/$IMAGE_REPOSITORY:$IMAGE_TAG"
