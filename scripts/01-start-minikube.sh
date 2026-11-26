#!/usr/bin/env bash
# Starts Minikube (Docker driver) with a CNI that ENFORCES NetworkPolicies (Calico) and enables the Ingress addon.
source "$(dirname "$0")/_common.sh"
need minikube; need kubectl
info "Starting Minikube (Docker driver, Calico CNI so NetworkPolicies are enforced)"
# NOTE: --cni can only be chosen when the cluster is CREATED. If you already have a cluster without Calico, run:
#       minikube delete   and then run this script again.
minikube start --driver=docker --cpus=2 --memory=4096 --cni=calico --container-runtime=docker
info "Enabling addons"
minikube addons enable ingress          # NGINX Ingress Controller (namespace ingress-nginx)
minikube addons enable storage-provisioner || true
info "Waiting for the Ingress controller to be ready (can take 1-2 minutes)"
kubectl -n ingress-nginx wait --for=condition=Ready pod -l app.kubernetes.io/component=controller --timeout=240s
ok "Minikube is ready"
kubectl get nodes
minikube addons list | grep -E "ingress |storage-provisioner " || true
