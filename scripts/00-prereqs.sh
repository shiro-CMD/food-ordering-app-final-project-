#!/usr/bin/env bash
# Checks that every tool needed for the deployment is installed. Prints versions (good for a screenshot).
source "$(dirname "$0")/_common.sh"
info "Checking prerequisites (macOS: brew install minikube kubectl; Docker Desktop must be running)"
for t in docker minikube kubectl curl python3; do need "$t"; done
docker version --format 'Docker engine: {{.Server.Version}}' || die "Docker is installed but not running. Start Docker Desktop."
minikube version --short
kubectl version --client
python3 --version
[ -f "$ROOT/.env" ] && ok ".env found" || warn ".env not found yet -> run: cp .env.example .env  and fill it in"
