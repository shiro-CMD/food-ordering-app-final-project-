#!/usr/bin/env bash
# Applies ALL Kubernetes YAML in the right order and waits until everything is Available.
source "$(dirname "$0")/_common.sh"
need kubectl
K="$ROOT/k8s"
kubectl get secret app-secrets -n "$NS" >/dev/null 2>&1 || die "Secret app-secrets not found. Run scripts/03-create-secrets.sh first."
info "1/8 namespace + config"; kubectl apply -f "$K/namespace.yaml" -f "$K/configmap.yaml"
info "2/8 storage (PV + PVC)"; kubectl apply -f "$K/storage/"
info "3/8 services";           kubectl apply -f "$K/services/" -f "$K/gateway/gateway-service.yaml"
info "4/8 deployments";        kubectl apply -f "$K/deployments/" -f "$K/gateway/gateway-deployment.yaml"
info "5/8 network policies";   kubectl apply -f "$K/networking/"
info "6/8 ingress";            kubectl apply -f "$K/ingress/"
info "7/8 waiting for rollouts (the first start downloads nothing, but pods wait for the cloud DB)"
for d in registration login menu order gateway frontend log-viewer; do kubectl -n "$NS" rollout status deployment/"$d" --timeout=240s; done
info "8/8 result"
kubectl -n "$NS" get deploy,pods,svc,ingress,pvc -o wide
ok "Deployed. Next: scripts/05-configure-dns.sh"
