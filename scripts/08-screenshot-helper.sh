#!/usr/bin/env bash
# ============================================================================
# GUIDED SCREENSHOT HELPER - produces CLEAN, READABLE, correctly named terminal screenshots.
#
#   ./scripts/08-screenshot-helper.sh            guided: shows each command on a clean screen, YOU press Cmd+Shift+4
#   ./scripts/08-screenshot-helper.sh --auto     macOS only: captures the whole screen for you with `screencapture`
#   ./scripts/08-screenshot-helper.sh --list     only list the screenshots this script covers
#   ./scripts/08-screenshot-helper.sh 3          start at step 3 (use after a mistake / to redo one)
#
# For every step it: (1) shows a title screen, (2) CLEARS the terminal, (3) prints ONLY "$ command" + its output
# (compact columns so lines do not wrap), (4) waits for your screenshot, (5) tells you the exact file name/folder.
# Do first (BEFORE this script, while the scripts run): screenshots of 01-start-minikube, 02-build-images, 04-deploy.
# ============================================================================
source "$(dirname "$0")/_common.sh"
set +e
load_env
BASE="http://$DOMAIN"; APIHOST="http://api.$DOMAIN"
SHOTS="$ROOT/screenshots"
MODE=manual; START=1; LIST=no
for a in "$@"; do case "$a" in --auto) MODE=auto;; --list) LIST=yes;; [0-9]*) START=$a;; esac; done
K() { kubectl -n "$NS" "$@"; }
code() { curl -s -m 15 -o /dev/null -w '%{http_code}' "$@"; }

# ------------------------------------------------------------- step functions (each prints what is shown in the screenshot)
s_pods()    { echo '$ kubectl -n food-ordering get pods'; K get pods; }
s_deploy()  { echo '$ kubectl -n food-ordering get deployments'; K get deploy; }
s_svc()     { echo '$ kubectl -n food-ordering get services'; K get svc; }
s_ingress() { echo '$ kubectl -n food-ordering get ingress'; K get ingress; echo; echo '$ kubectl -n food-ordering describe ingress food-ordering-fanout   (rules only)'; K describe ingress food-ordering-fanout | sed -n '/Rules:/,/Annotations:/p' | sed '$d'; }
s_cfg()     { echo '$ kubectl -n food-ordering get configmap,secret'; K get configmap,secret; }
s_tree()    { echo '$ find k8s -name "*.yaml" | sort'; (cd "$ROOT" && find k8s -name '*.yaml' | sort); }
s_gwstatus(){ echo "\$ curl -i $BASE/api/status"; curl -s -i -m 15 "$BASE/api/status" | tr -d '\r' | grep -vE '^(Date|Connection|Content-Length|ETag|Vary|Access)'; echo; }
s_auth()    { local e="shot$(date +%s)@example.com" t; echo "\$ # register a customer and test the gateway security rules"
              curl -s -m 15 -o /dev/null -X POST -H 'Content-Type: application/json' -d "{\"name\":\"Shot\",\"email\":\"$e\",\"password\":\"Passw0rd1\"}" "$BASE/api/register"
              t=$(curl -s -m 15 -X POST -H 'Content-Type: application/json' -d "{\"email\":\"$e\",\"password\":\"Passw0rd1\"}" "$BASE/api/login" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
              printf '%-62s -> HTTP %s\n' "GET  /api/menu  (no token)" "$(code "$BASE/api/menu")"
              printf '%-62s -> HTTP %s\n' "GET  /api/menu  (customer token)" "$(code -H "Authorization: Bearer $t" "$BASE/api/menu")"
              printf '%-62s -> HTTP %s\n' "POST /api/menu  (customer token: admin only)" "$(code -X POST -H "Authorization: Bearer $t" -H 'Content-Type: application/json' -d '{"name":"x","price":1}' "$BASE/api/menu")"
              printf '%-62s -> HTTP %s\n' "GET  /api/menu  (forged token)" "$(code -H 'Authorization: Bearer abc.def.ghi' "$BASE/api/menu")"; }
s_gwlogs()  { echo '$ kubectl -n food-ordering logs deploy/gateway --tail=6'; K logs deploy/gateway --tail=6 | cut -c1-118; }
s_direct()  { echo "\$ # clients cannot reach a microservice directly: every path except the gateway's is 404/401"
              for u in "$BASE/menu" "$BASE/orders" "$APIHOST/menu"; do printf 'GET %-34s -> HTTP %s\n' "$u" "$(code "$u")"; done
              printf 'GET %-34s -> HTTP %s\n' "$BASE/api/menu (no token)" "$(code "$BASE/api/menu")"
              echo; echo '$ kubectl -n food-ordering get ingress -o jsonpath=... (backends the Ingress exposes)'
              K get ingress -o jsonpath='{range .items[*].spec.rules[*].http.paths[*]}{.backend.service.name}{"\n"}{end}' | sort | uniq -c
              echo; echo '$ kubectl -n food-ordering get svc   (TYPE column)'; K get svc -o custom-columns=NAME:.metadata.name,TYPE:.spec.type,PORT:.spec.ports[0].port; }
s_netpol()  { echo '$ kubectl -n food-ordering get networkpolicy'; K get networkpolicy; }
s_intruder(){ echo '$ kubectl run intruder ...  wget http://menu:8083/health      (a random Pod tries to reach the menu service)'
              kubectl -n "$NS" run intruder --rm -i --restart=Never --image=busybox:1.37.0 --labels=app=intruder --command -- wget -T 6 -qO- http://menu:8083/health 2>&1 | grep -iE "timed out|wget:|error" | head -2
              echo; echo '$ kubectl exec deploy/gateway -- wget -qO- http://menu:8083/health      (the gateway Pod IS allowed)'; K exec deploy/gateway -- wget -qO- -T 6 http://menu:8083/health; echo; }
s_cors()    { echo "\$ curl -i -X OPTIONS -H 'Origin: http://$DOMAIN' $APIHOST/api/menu"; curl -s -i -m 15 -X OPTIONS -H "Origin: http://$DOMAIN" -H 'Access-Control-Request-Method: POST' -H 'Access-Control-Request-Headers: authorization,content-type' "$APIHOST/api/menu" | tr -d '\r' | grep -iE '^HTTP|access-control'; }
s_dblog()   { echo '$ kubectl -n food-ordering logs deploy/<service> | grep "MongoDB connected"'; for s in registration login menu order; do printf '%-13s ' "$s"; K logs deploy/$s --tail=200 | grep -m1 'MongoDB connected' | cut -c1-90; done; }
s_nodb()    { echo '$ kubectl get pods,deploy,statefulset,svc -A -o name | grep -iE "mongo|mysql|postgres"'; kubectl get pods,deploy,statefulset,svc -A -o name | grep -iE 'mongo|mysql|postgres' || echo "(no database objects inside the cluster - the database is MongoDB Atlas in the cloud)"; }
s_crud()    { local a="shotadm$(date +%s)@example.com" at id oid ct c="shotcus$(date +%s)@example.com"; H=(-H 'Content-Type: application/json')
              echo '$ # CRUD through the gateway (admin + customer)'
              curl -s -m 15 -o /dev/null -X POST "${H[@]}" -d "{\"name\":\"A\",\"email\":\"$a\",\"password\":\"Passw0rd1\",\"role\":\"ADMIN\",\"adminKey\":\"$ADMIN_KEY\"}" "$BASE/api/register"
              curl -s -m 15 -o /dev/null -X POST "${H[@]}" -d "{\"name\":\"C\",\"email\":\"$c\",\"password\":\"Passw0rd1\"}" "$BASE/api/register"
              at=$(curl -s -m 15 -X POST "${H[@]}" -d "{\"email\":\"$a\",\"password\":\"Passw0rd1\"}" "$BASE/api/login" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
              ct=$(curl -s -m 15 -X POST "${H[@]}" -d "{\"email\":\"$c\",\"password\":\"Passw0rd1\"}" "$BASE/api/login" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
              id=$(curl -s -m 15 -X POST "${H[@]}" -H "Authorization: Bearer $at" -d '{"name":"Demo Burger","price":6.5,"category":"Main"}' "$BASE/api/menu" | python3 -c 'import sys,json;print(json.load(sys.stdin)["_id"])')
              printf '%-52s -> %s\n' "CREATE menu item   POST /api/menu" "created id ...${id: -6}"
              printf '%-52s -> HTTP %s\n' "READ   menu item   GET  /api/menu/<id>" "$(code -H "Authorization: Bearer $ct" "$BASE/api/menu/$id")"
              printf '%-52s -> HTTP %s\n' "UPDATE menu item   PUT  /api/menu/<id>  price=8" "$(code -X PUT "${H[@]}" -H "Authorization: Bearer $at" -d '{"price":8}' "$BASE/api/menu/$id")"
              oid=$(curl -s -m 15 -X POST "${H[@]}" -H "Authorization: Bearer $ct" -d "{\"items\":[{\"menuItemId\":\"$id\",\"qty\":2}]}" "$BASE/api/orders" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["_id"],d["total"])')
              printf '%-52s -> id ...%s total=%s\n' "CREATE order       POST /api/orders (qty 2 x 8)" "$(echo $oid | cut -d' ' -f1 | tail -c 7)" "$(echo $oid | cut -d' ' -f2)"
              oid=$(echo $oid | cut -d' ' -f1)
              printf '%-52s -> HTTP %s\n' "UPDATE order       PUT  /api/orders/<id>/status" "$(code -X PUT "${H[@]}" -H "Authorization: Bearer $at" -d '{"status":"PREPARING"}' "$BASE/api/orders/$oid/status")"
              printf '%-52s -> HTTP %s\n' "DELETE order       DELETE /api/orders/<id>" "$(code -X DELETE -H "Authorization: Bearer $at" "$BASE/api/orders/$oid")"
              printf '%-52s -> HTTP %s\n' "DELETE menu item   DELETE /api/menu/<id>" "$(code -X DELETE -H "Authorization: Bearer $at" "$BASE/api/menu/$id")"; }
s_hosts()   { echo '$ grep food-ordering /etc/hosts'; grep food-ordering /etc/hosts; }
s_dns()     { echo "\$ python3 -c \"import socket; ...gethostbyname('$DOMAIN')\""; python3 -c "import socket;[print(f'{h:<16} -> {socket.gethostbyname(h)}') for h in ('$DOMAIN','api.$DOMAIN')]"
              echo; if command -v dscacheutil >/dev/null; then echo "\$ dscacheutil -q host -a name $DOMAIN"; dscacheutil -q host -a name "$DOMAIN"; else echo "\$ getent hosts $DOMAIN"; getent hosts "$DOMAIN"; fi; }
s_apihost() { echo "\$ curl -i $APIHOST/api/status      (second host name, same Ingress)"; curl -s -i -m 15 "$APIHOST/api/status" | tr -d '\r' | grep -vE '^(Date|Connection|Content-Length|ETag|Vary|Access)'; echo; }
s_k8sdns()  { echo '$ kubectl run dnsutils ... nslookup menu.food-ordering.svc.cluster.local     (Kubernetes DNS)'; kubectl -n "$NS" run dnsutils --rm -i --restart=Never --image=busybox:1.37.0 --command -- nslookup menu.food-ordering.svc.cluster.local 2>&1 | grep -vE "^If you|pod \"dnsutils\"|Warning|would violate|allowPriv|unrestricted|runAsNonRoot|seccomp|^$"; }
s_pvpvc()   { echo '$ kubectl get pv shared-logs-pv'; kubectl get pv shared-logs-pv; echo; echo '$ kubectl -n food-ordering get pvc shared-logs-pvc'; K get pvc shared-logs-pvc; echo; echo '$ # Pods that mount the claim'; K get pods -o custom-columns=POD:.metadata.name,CLAIM:.spec.volumes[*].persistentVolumeClaim.claimName | grep -E "POD|shared-logs"; }
s_wr()      { local w r; w=$(K get pod -l app=order -o jsonpath='{.items[0].metadata.name}'); r=$(K get pod -l app=log-viewer -o jsonpath='{.items[0].metadata.name}')
              echo "\$ # CONTAINER A  ($w)  WRITES a file into the shared volume"; K exec "$w" -- sh -c 'echo "shared-volume demo: written by $(hostname) at $(date -u +%FT%TZ)" >> /var/log/app/shared-demo.txt' && echo "written."
              echo; echo "\$ # CONTAINER B  ($r)  a DIFFERENT Pod READS the same file"; K exec "$r" -- cat /var/log/app/shared-demo.txt | tail -n 3
              echo; echo "\$ # the reader mounts the volume READ-ONLY - a write must fail"; K exec "$r" -- sh -c 'echo x >> /var/log/app/shared-demo.txt' 2>&1 | tail -n 1; }
s_applogs() { local r; r=$(K get pod -l app=log-viewer -o jsonpath='{.items[0].metadata.name}'); echo "\$ kubectl exec $r -- ls -l /var/log/app"; K exec "$r" -- ls -l /var/log/app | cut -c1-100; echo; echo '$ ... tail -n 3 orders.log   (written by the order Pods)'; K exec "$r" -- tail -n 3 /var/log/app/orders.log | cut -c1-130; echo; echo '$ ... tail -n 2 gateway-access.log   (written by the gateway Pods)'; K exec "$r" -- tail -n 2 /var/log/app/gateway-access.log | cut -c1-130; }
s_persist() { echo '$ kubectl delete pod -l "app in (order,log-viewer)"        (destroy the writer AND reader Pods)'; K delete pod -l 'app in (order,log-viewer)' --wait=true | cut -c1-100; K rollout status deploy/order --timeout=180s >/dev/null; K rollout status deploy/log-viewer --timeout=180s >/dev/null
              echo; echo '$ kubectl get pods -l "app in (order,log-viewer)"      (brand-new Pods)'; K get pods -l 'app in (order,log-viewer)'; local r; r=$(K get pod -l app=log-viewer -o jsonpath='{.items[0].metadata.name}')
              echo; echo "\$ kubectl exec $r -- cat /var/log/app/shared-demo.txt   (data written BEFORE the restart)"; K exec "$r" -- cat /var/log/app/shared-demo.txt | tail -n 3; }
LATEST() { ls -t "$ROOT"/evidence/verification-*.txt 2>/dev/null | head -1; }
s_vsum()    { local f; f=$(LATEST); [ -n "$f" ] || { echo "Run ./scripts/06-verify.sh first"; return; }; echo "\$ tail -n 8 evidence/$(basename "$f")"; tail -n 8 "$f"; }
s_vall()    { local f; f=$(LATEST); [ -n "$f" ] || { echo "Run ./scripts/06-verify.sh first"; return; }; echo "\$ # one line per test: id, objective, result      (full detail: evidence/$(basename "$f"))"
              awk '/^TEST /{t=$0} /^RESULT/{printf "%-3s %-86.86s %s\n", substr(t,6,3), substr(t,10), $3}' "$f" | sed 's/^\([A-Z][0-9]*\):/\1 /'; }
s_local()   { echo '$ tail -n 12 evidence/01-local-application-tests.txt'; tail -n 12 "$ROOT/evidence/01-local-application-tests.txt" | cut -c1-110; }

# ------------------------------------------------------------- the list: folder | file | title | function
STEPS=(
"03-pods-and-services|01-pods-running.png|All Pods Running and Ready (2 replicas)|s_pods"
"03-pods-and-services|02-deployments-available.png|Deployments Available|s_deploy"
"03-pods-and-services|03-services-clusterip.png|Services are ClusterIP only|s_svc"
"03-pods-and-services|04-ingress.png|Ingress: both hosts go to the gateway|s_ingress"
"03-pods-and-services|05-configmap-secret.png|ConfigMap and Secret (names only)|s_cfg"
"02-kubernetes-deployment|04-yaml-tree.png|Kubernetes YAML directory structure|s_tree"
"04-api-gateway|01-gateway-status.png|API Gateway reachable through the domain|s_gwstatus"
"04-api-gateway|02-gateway-401-403.png|Gateway security: 401 / 200 / 403|s_auth"
"04-api-gateway|03-gateway-logs.png|Gateway request log (JSON, no tokens)|s_gwlogs"
"04-api-gateway|04-no-direct-access.png|No direct access to microservices|s_direct"
"04-api-gateway|05-cors-preflight.png|CORS preflight|s_cors"
"04-api-gateway|06-networkpolicies.png|NetworkPolicies applied|s_netpol"
"04-api-gateway|07-intruder-blocked.png|NetworkPolicy blocks a random Pod, allows the gateway|s_intruder"
"05-cloud-database|02-db-connected-logs.png|Services connected to MongoDB Atlas|s_dblog"
"05-cloud-database|03-no-db-in-cluster.png|No database inside the cluster|s_nodb"
"05-cloud-database|05-crud.png|CRUD operations through the gateway|s_crud"
"06-fanout-dns|01-hosts-entry.png|DNS: hosts entry for the domain|s_hosts"
"06-fanout-dns|02-dns-resolution.png|DNS resolution of the domain names|s_dns"
"06-fanout-dns|04-api-host.png|Second host name api.<domain> works|s_apihost"
"06-fanout-dns|05-k8s-dns.png|Kubernetes (CoreDNS) service discovery|s_k8sdns"
"07-shared-volumes|01-pv-pvc-bound.png|PV and PVC Bound (ReadWriteMany)|s_pvpvc"
"07-shared-volumes|02-write-read.png|Pod A writes, a different Pod B reads (and read-only)|s_wr"
"07-shared-volumes|05-app-logs.png|Real application logs on the shared volume|s_applogs"
"07-shared-volumes|04-persistence.png|Data survives deleting the Pods|s_persist"
"09-testing|01-verify-summary.png|Verification suite summary|s_vsum"
"09-testing|02-verify-all-tests.png|All tests, one line each|s_vall"
"09-testing|05-local-tests.png|Application tests (local)|s_local"
)
N=${#STEPS[@]}
if [ "$LIST" = yes ]; then i=0; for s in "${STEPS[@]}"; do i=$((i+1)); IFS='|' read -r d f t fn <<<"$s"; printf '%2d. screenshots/%-28s %-26s %s\n' $i "$d/" "$f" "$t"; done; exit 0; fi

command -v kubectl >/dev/null || die "kubectl not found"
printf '\e[8;42;112t' 2>/dev/null          # ask the terminal for 112 columns x 42 rows (works in Terminal.app / iTerm2)
clear
cat <<MSG
SCREENSHOT HELPER  -  $N terminal screenshots, mode: $MODE

BEFORE you start:
  * Terminal font size 16-18 pt (Terminal > Settings > Profiles > Text).  Window ~110 columns wide.
  * Close notifications / other windows. Do not show .env, passwords or the Atlas connection string.
  * kubectl must point at Minikube and 'minikube tunnel' must be running (macOS).
  * Already done earlier? screenshots of scripts 01, 02 and 04 (taken while they ran).

For each step you will see a title screen. Press Enter -> the screen is cleared and ONLY the command and its
output are shown. $( [ "$MODE" = auto ] && echo "The helper captures the screen automatically." || echo "Take the screenshot (Cmd+Shift+4, then Space, then click the Terminal window), then press Enter." )
Keys on the title screen:  Enter = run   s = skip   q = quit
MSG
read -r -p "Press Enter to begin... " _
i=0
for s in "${STEPS[@]}"; do
  i=$((i+1)); [ "$i" -lt "$START" ] && continue
  IFS='|' read -r d f t fn <<<"$s"; out="$SHOTS/$d/$f"; mkdir -p "$SHOTS/$d"
  while true; do
    clear; printf '\033[1mSTEP %d / %d\033[0m   %s\n\n  save as:  screenshots/%s/%s\n\n' "$i" "$N" "$t" "$d" "$f"
    read -r -p "  [Enter] run   [s] skip   [q] quit : " k; [ "$k" = q ] && exit 0; [ "$k" = s ] && break
    clear; $fn 2>&1; echo
    if [ "$MODE" = auto ]; then
      command -v screencapture >/dev/null || die "screencapture not found: use manual mode (omit --auto)"
      sleep 1; screencapture -x "$out"; printf '\n(captured -> %s)\n' "screenshots/$d/$f"; sleep 1
    else
      read -r -s -p "" _     # silent wait: take your screenshot now, then press Enter (no prompt text on screen)
    fi
    clear; printf 'Done: screenshots/%s/%s\n\n' "$d" "$f"; read -r -p "  [Enter] next   [r] redo this step : " k; [ "$k" = r ] || break
  done
done
clear
cat <<MSG
Terminal screenshots finished.   Check them:  open "$SHOTS"      (every image must be sharp and fully readable)

STILL TO DO BY HAND (browser / web consoles) - see screenshots/CAPTURE_GUIDE.md:
  05-cloud-database/01-atlas-cluster.png        Atlas console: cluster + Network Access (hide secrets)
  05-cloud-database/04-atlas-collections.png    Atlas > Browse Collections > foodapp (users, menuitems, orders)
  06-fanout-dns/03-ui-through-domain.png        browser at http://$DOMAIN
  08-application-functionality/01..04           login page, admin menu, customer order, admin orders
  08-application-functionality/05..06 + 09-testing/03,04   from the verify output (pod restart, menu down)
Then build the final report with the pictures in place:   python3 report/insert_screenshots.py
MSG
