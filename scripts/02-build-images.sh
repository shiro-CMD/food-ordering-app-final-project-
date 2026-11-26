#!/usr/bin/env bash
# Builds the 6 application images DIRECTLY INSIDE Minikube's Docker, so no registry and no "image load" is needed.
source "$(dirname "$0")/_common.sh"
need minikube; need docker
info "Pointing this shell's Docker client at Minikube's Docker daemon"
eval "$(minikube -p minikube docker-env)"
for s in "${SERVICES[@]}"; do
  info "Building food-ordering/$s:1.0.0"
  docker build -t "food-ordering/$s:1.0.0" "$ROOT/$([ "$s" = frontend ] && echo frontend || echo "$s")"
done
ok "Images available inside Minikube:"
docker images | grep -E "^food-ordering/|REPOSITORY"
# Alternative (if you build with your normal Docker instead): minikube image load food-ordering/<name>:1.0.0
