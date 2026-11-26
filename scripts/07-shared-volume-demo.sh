#!/usr/bin/env bash
# Step-by-step SHARED STORAGE demonstration (take screenshots of this output).
# Container A (an order Pod) writes -> Container B (the log-viewer Pod, a DIFFERENT Pod) reads the same file.
source "$(dirname "$0")/_common.sh"; need kubectl
K() { kubectl -n "$NS" "$@"; }
info "1. The PersistentVolume and the claim bound to it"
kubectl get pv shared-logs-pv; K get pvc shared-logs-pvc
info "2. Which Pods mount the claim (access mode ReadWriteMany)"
K get pods -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,VOLUME:.spec.volumes[*].persistentVolumeClaim.claimName
info "3. Container A (order Pod) WRITES a line into the shared volume"
WRITER=$(K get pod -l app=order -o jsonpath='{.items[0].metadata.name}'); echo "writer pod: $WRITER"
K exec "$WRITER" -- sh -c 'echo "demo: written by $(hostname) at $(date -u +%FT%TZ)" >> /var/log/app/shared-demo.txt'
info "4. Container B (log-viewer Pod, a different Pod) READS the same file"
READER=$(K get pod -l app=log-viewer -o jsonpath='{.items[0].metadata.name}'); echo "reader pod: $READER"
K exec "$READER" -- cat /var/log/app/shared-demo.txt
info "5. The reader mounts the volume READ-ONLY (a write must fail)"
K exec "$READER" -- sh -c 'echo x >> /var/log/app/shared-demo.txt' 2>&1 | tail -1 || true
info "6. Real application logs written by the order and gateway Pods (last lines)"
K exec "$READER" -- sh -c 'ls -l /var/log/app; tail -n 3 /var/log/app/orders.log; tail -n 3 /var/log/app/gateway-access.log' || true
info "7. PERSISTENCE: delete the writer AND reader Pods, wait for new ones, read again"
K delete pod -l 'app in (order,log-viewer)' --wait=true
K rollout status deploy/order --timeout=180s; K rollout status deploy/log-viewer --timeout=180s
READER=$(K get pod -l app=log-viewer -o jsonpath='{.items[0].metadata.name}'); echo "NEW reader pod: $READER"
K exec "$READER" -- cat /var/log/app/shared-demo.txt
ok "The file written before the restart is still there: the volume outlives the Pods."
