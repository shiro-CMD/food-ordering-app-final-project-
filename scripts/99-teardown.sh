#!/usr/bin/env bash
# Removes the application from the cluster. Add "--all" to also delete the PV and stop Minikube.
source "$(dirname "$0")/_common.sh"
kubectl delete namespace "$NS" --ignore-not-found
if [ "${1:-}" = "--all" ]; then kubectl delete pv shared-logs-pv --ignore-not-found; minikube stop; fi
ok "Done"
