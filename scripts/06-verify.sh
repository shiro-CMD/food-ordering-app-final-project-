#!/usr/bin/env bash
# ============================================================================
# FULL VERIFICATION SUITE. Every test prints: objective, exact command, expected result,
# ACTUAL output and PASS/FAIL. The whole run is saved to evidence/verification-<time>.txt.
# Run AFTER scripts 01-05 (and `minikube tunnel` running on macOS/Windows).
# Nothing here is faked: if something is broken the test says FAIL.
# ============================================================================
source "$(dirname "$0")/_common.sh"
set +e
need kubectl; need curl; need python3; load_env
mkdir -p "$ROOT/evidence"
LOG="$ROOT/evidence/verification-$(date +%Y%m%d-%H%M%S).txt"
exec > >(tee "$LOG") 2>&1

BASE="http://$DOMAIN"; APIHOST="http://api.$DOMAIN"
STAMP="$(date +%s)"; TMP="$(mktemp -d)"
ADM_EMAIL="admin$STAMP@example.com"; CUS_EMAIL="cust$STAMP@example.com"; PW="Passw0rd$STAMP"
PASS=0; FAIL=0; FAILED=""
K() { kubectl -n "$NS" "$@"; }
jget() { python3 -c "import sys,json;d=json.load(sys.stdin);print(d$1)" 2>/dev/null; }
# call METHOD PATH [TOKEN] [JSON]  -> prints body, then HTTP status on the last line
call() {
  local m=$1 p=$2 tok=${3:-} body=${4:-} url=${5:-$BASE}
  local a=(-s -m 20 -X "$m" -w $'\n%{http_code}' -H 'Content-Type: application/json')
  [ -n "$tok" ] && a+=(-H "Authorization: Bearer $tok"); [ -n "$body" ] && a+=(-d "$body")
  curl "${a[@]}" "$url$p"
}
code() { tail -n 1; }           # last line = HTTP status
body() { sed '$d'; }            # everything except the last line

# t ID "objective" "expected" COMMAND(string or function name) 'check expression using $OUT and $RC'
t() {
  local id=$1 obj=$2 exp=$3 cmd=$4 chk=$5 shown
  if declare -f "$cmd" >/dev/null 2>&1; then shown="$(declare -f "$cmd" | sed '1,2d;$d' | sed 's/^    //')"; else shown="$cmd"; fi
  echo "------------------------------------------------------------------------------"
  echo "TEST $id: $obj"
  echo "COMMAND : $(echo "$shown" | sed '2,$s/^/          /')"
  echo "EXPECTED: $exp"
  OUT="$(eval "$cmd" 2>&1)"; RC=$?
  echo "ACTUAL  :"; echo "$OUT" | head -n 30 | sed 's/^/    /'
  if eval "$chk"; then echo "RESULT  : PASS"; PASS=$((PASS+1)); else echo "RESULT  : FAIL"; FAIL=$((FAIL+1)); FAILED="$FAILED $id"; fi
}

echo "=============================================================================="
echo " FOOD ORDERING - KUBERNETES VERIFICATION      $(date)"
echo " cluster: $(kubectl config current-context)   domain: $DOMAIN"
echo "=============================================================================="

# ----------------------------------------------------------------- A. Kubernetes objects
c_pods()    { K get pods -o wide; }
t A1 "All Pods reach Running and fully Ready" "every Pod Running with READY n/n" c_pods \
 '[ $RC = 0 ] && [ $(echo "$OUT" | tail -n +2 | wc -l) -ge 10 ] && ! echo "$OUT" | tail -n +2 | awk "{split(\$2,a,\"/\"); if(\$3!=\"Running\"||a[1]!=a[2]) bad=1} END{exit !bad}"'
c_deploy()  { K get deploy -o custom-columns=NAME:.metadata.name,DESIRED:.spec.replicas,AVAILABLE:.status.availableReplicas --no-headers; }
t A2 "All Deployments become Available" "AVAILABLE equals DESIRED for all 7 Deployments" c_deploy \
 '[ $(echo "$OUT" | wc -l) -eq 7 ] && echo "$OUT" | awk "\$2!=\$3{bad=1} END{exit bad}"'
c_svc()     { K get svc -o custom-columns=NAME:.metadata.name,TYPE:.spec.type,PORT:.spec.ports[0].port,TARGET:.spec.ports[0].targetPort --no-headers; }
t A3 "Kubernetes Services exist and are internal only (no NodePort / LoadBalancer)" "6 Services, all ClusterIP" c_svc \
 '[ $(echo "$OUT" | wc -l) -eq 6 ] && ! echo "$OUT" | grep -qE "NodePort|LoadBalancer"'
c_cfg()     { K get configmap app-config -o jsonpath='{.data}'; echo; echo "secret keys (values hidden):"; K get secret app-secrets -o jsonpath='{.data}' | python3 -c "import sys,json;print(sorted(json.load(sys.stdin).keys()))"; }
t A4 "ConfigMap holds config; Secret holds credentials" "ConfigMap has service URLs; Secret has MONGO_URI, JWT_SECRET, ADMIN_KEY" c_cfg \
 'echo "$OUT" | grep -q REGISTRATION_URL && echo "$OUT" | grep -q "MONGO_URI" && echo "$OUT" | grep -q ADMIN_KEY'
c_probes()  { K get deploy -o jsonpath='{range .items[*]}{.metadata.name}{" readiness="}{.spec.template.spec.containers[0].readinessProbe.httpGet.path}{" liveness="}{.spec.template.spec.containers[0].livenessProbe.httpGet.path}{" cpu-req="}{.spec.template.spec.containers[0].resources.requests.cpu}{" mem-limit="}{.spec.template.spec.containers[0].resources.limits.memory}{"\n"}{end}'; }
t A5 "Readiness + liveness probes and resource requests/limits are configured" "every Deployment (except log-viewer probes) shows paths and limits" c_probes \
 'echo "$OUT" | grep -v "^log-viewer" | grep -qv "readiness= " && ! echo "$OUT" | grep -v "^log-viewer" | grep -qE "readiness= |mem-limit=$"'
c_ing()     { K get ingress food-ordering-fanout; K describe ingress food-ordering-fanout | sed -n '/Rules:/,/Annotations:/p'; }
t A6 "Ingress sends BOTH host names to the API Gateway only" "aupp.com and api.aupp.com -> gateway:8080; no other backend" c_ing \
 'echo "$OUT" | grep -q "$DOMAIN" && echo "$OUT" | grep -q "api.$DOMAIN" && echo "$OUT" | grep -q "gateway:8080" && ! echo "$OUT" | grep -qE "frontend|registration|login|menu|order:"'

# ----------------------------------------------------------------- B. DNS + access through the domain
c_dns()     { python3 -c "import socket;[print(h,'->',socket.gethostbyname(h)) for h in ('$DOMAIN','api.$DOMAIN')]"; }
t B1 "Fanout DNS: both host names resolve" "$DOMAIN and api.$DOMAIN resolve to an IP" c_dns '[ $RC = 0 ] && [ $(echo "$OUT" | wc -l) -eq 2 ]'
c_ui()      { curl -s -m 15 -o /dev/null -w 'HTTP %{http_code}\n' "$BASE/"; curl -s -m 15 "$BASE/" | grep -o '<title>.*</title>'; echo -n "added by the gateway -> "; curl -s -m 15 -I "$BASE/" | tr -d '\r' | grep -i '^x-request-id'; }
t B2 "Web UI is served through the domain AND passes through the API Gateway" "HTTP 200, page title, and an X-Request-Id header that only the gateway adds" c_ui 'echo "$OUT" | grep -q "HTTP 200" && echo "$OUT" | grep -q "AUPP Food Ordering" && echo "$OUT" | grep -qi "x-request-id: "'
c_gw()      { curl -s -m 15 -i "$BASE/api/status"; }
t B3 "API Gateway reachable through the domain (fanout path /api)" "HTTP 200 and all 4 backend services up" c_gw \
 'echo "$OUT" | head -n1 | grep -q 200 && echo "$OUT" | grep -q "\"status\":\"ok\"" && echo "$OUT" | grep -q "\"menu\":\"up\""'
c_gw2()     { curl -s -m 15 -i "$APIHOST/api/status"; }
t B4 "Name-based virtual host api.$DOMAIN also reaches the gateway" "HTTP 200 and status ok" c_gw2 'echo "$OUT" | head -n1 | grep -q 200 && echo "$OUT" | grep -q "\"status\":\"ok\""'

# ----------------------------------------------------------------- C. Cloud database
c_uri()     { K get secret app-secrets -o jsonpath='{.data.MONGO_URI}' | python3 -c "import sys,base64,re;u=base64.b64decode(sys.stdin.read()).decode();print(re.sub(r'(mongodb(\+srv)?://)[^@]*@',r'\1***:***@',u).split('?')[0])"; }
t C1 "The database in use is a CLOUD host (credentials masked)" "host ends with mongodb.net (MongoDB Atlas)" c_uri 'echo "$OUT" | grep -q "mongodb.net"'
c_nodb()    { kubectl get pods,deploy,statefulset,svc -A -o name | grep -iE 'mongo|mysql|postgres|mariadb|redis' || echo "none found"; }
t C2 "NO database runs inside the cluster" "no mongo/mysql/postgres Pods, Deployments, StatefulSets or Services" c_nodb '[ "$OUT" = "none found" ]'
c_dblog()   { for s in registration login menu order; do echo "[$s] $(K logs deploy/$s --tail=200 | grep -m1 'MongoDB connected')"; done; }
t C3 "Every database-backed service logged a successful MongoDB connection" "4 lines containing 'MongoDB connected'" c_dblog '[ $(echo "$OUT" | grep -c "MongoDB connected") -eq 4 ]'
c_ready()   { for p in registration:8081 login:8082 menu:8083 order:8085; do printf "%s: " "${p%%:*}"; K exec deploy/gateway -- wget -qO- -T 5 "http://$p/ready"; echo; done; }
t C4 "Each service's /ready endpoint reports database=connected" "4 x {status:ready, database:connected}" c_ready '[ $(echo "$OUT" | grep -c "\"database\":\"connected\"") -eq 4 ]'

# ----------------------------------------------------------------- D. Application functionality + CRUD (all through the gateway/domain)
c_regA()    { call POST /api/register "" "{\"name\":\"Admin\",\"email\":\"$ADM_EMAIL\",\"password\":\"$PW\",\"role\":\"ADMIN\",\"adminKey\":\"$ADMIN_KEY\"}"; }
t D1 "CREATE user: register an ADMIN (needs ADMIN_KEY from .env)" "HTTP 201, role ADMIN, no password in reply" c_regA '[ "$(echo "$OUT" | code)" = 201 ] && echo "$OUT" | grep -q ADMIN && ! echo "$OUT" | grep -qi passw'
c_regC()    { call POST /api/register "" "{\"name\":\"Customer\",\"email\":\"$CUS_EMAIL\",\"password\":\"$PW\"}"; }
t D2 "CREATE user: register a CUSTOMER" "HTTP 201, role CUSTOMER" c_regC '[ "$(echo "$OUT" | code)" = 201 ] && echo "$OUT" | grep -q CUSTOMER'
ADM=$(call POST /api/login "" "{\"email\":\"$ADM_EMAIL\",\"password\":\"$PW\"}" | body | jget "['token']")
CUS=$(call POST /api/login "" "{\"email\":\"$CUS_EMAIL\",\"password\":\"$PW\"}" | body | jget "['token']")
c_login()   { echo "admin token : ${ADM:0:12}...(${#ADM} chars)"; echo "customer tok: ${CUS:0:12}...(${#CUS} chars)"; call POST /api/login "" "{\"email\":\"$CUS_EMAIL\",\"password\":\"wrong-password\"}" | code; }
t D3 "Login returns JWTs; wrong password is rejected" "two tokens, then HTTP 401 for the wrong password" c_login '[ ${#ADM} -gt 40 ] && [ ${#CUS} -gt 40 ] && [ "$(echo "$OUT" | tail -n1)" = 401 ]'
c_noauth()  { call GET /api/menu "" | code; call GET /api/menu "$CUS" | code; call POST /api/menu "$CUS" '{"name":"x","price":1}' | code; }
t D4 "Gateway security: no token=401, customer can read menu=200, customer cannot create=403" "401 / 200 / 403" c_noauth '[ "$(echo "$OUT" | tr "\n" " ")" = "401 200 403 " ]'
c_mcreate() { R=$(call POST /api/menu "$ADM" '{"name":"Verify Pizza","description":"test item","price":9.5,"category":"Test"}'); echo "$R" | body | jget "['_id']" > "$TMP/item"; echo "$R"; }
t D5 "MENU CREATE (cloud DB write)" "HTTP 201 and an _id" c_mcreate '[ "$(echo "$OUT" | code)" = 201 ] && [ -s "$TMP/item" ]'
ITEM() { cat "$TMP/item" 2>/dev/null; }
c_mread()   { call GET "/api/menu/$(ITEM)" "$CUS"; }
t D6 "MENU READ (cloud DB read)" "HTTP 200 and name Verify Pizza" c_mread '[ "$(echo "$OUT" | code)" = 200 ] && echo "$OUT" | grep -q "Verify Pizza"'
c_mupd()    { call PUT "/api/menu/$(ITEM)" "$ADM" '{"price":11}'; }
t D7 "MENU UPDATE" "HTTP 200 and price 11" c_mupd '[ "$(echo "$OUT" | code)" = 200 ] && echo "$OUT" | grep -q "\"price\":11"'
c_ocreate() { R=$(call POST /api/orders "$CUS" "{\"items\":[{\"menuItemId\":\"$(ITEM)\",\"qty\":2}]}"); echo "$R" | body | jget "['_id']" > "$TMP/order"; echo "$R"; }
t D8 "ORDER CREATE: order-service -> menu-service call (price taken from menu: 11 x 2)" "HTTP 201, total 22" c_ocreate '[ "$(echo "$OUT" | code)" = 201 ] && echo "$OUT" | grep -q "\"total\":22"'
ORD() { cat "$TMP/order" 2>/dev/null; }
c_oread()   { call GET /api/orders/my "$CUS" | code; call GET /api/orders "$ADM" | code; call GET /api/orders "$CUS" | code; }
t D9 "ORDER READ: customer sees own, admin sees all, customer cannot see all" "200 / 200 / 403" c_oread '[ "$(echo "$OUT" | tr "\n" " ")" = "200 200 403 " ]'
c_oupd()    { call PUT "/api/orders/$(ORD)/status" "$ADM" '{"status":"PREPARING"}'; }
t D10 "ORDER UPDATE (admin sets status)" "HTTP 200, status PREPARING" c_oupd '[ "$(echo "$OUT" | code)" = 200 ] && echo "$OUT" | grep -q PREPARING'
c_lb()      { for i in 1 2 3 4 5 6 7 8 9 10; do curl -s -m 15 -o /dev/null -D - -H "Authorization: Bearer $CUS" "$BASE/api/orders/my" | tr -d '\r' | grep -i '^x-served-by'; done | sort | uniq -c; }
t D11 "Load balancing: the 'order' Service spreads requests over its 2 Pods" "at least 2 different X-Served-By values" c_lb '[ $(echo "$OUT" | grep -c "order-") -ge 2 ]'
c_cors()    { curl -s -m 15 -i -X OPTIONS -H "Origin: http://$DOMAIN" -H 'Access-Control-Request-Method: POST' -H 'Access-Control-Request-Headers: authorization,content-type' "$APIHOST/api/menu" | tr -d '\r' | grep -iE '^HTTP|access-control-allow-(origin|methods|headers)'; }
t D12 "CORS preflight from the allowed origin" "HTTP 204 + Access-Control-Allow-Origin" c_cors 'echo "$OUT" | head -n1 | grep -q 204 && echo "$OUT" | grep -qi "access-control-allow-origin: http://$DOMAIN"'
c_glog()    { K logs deploy/gateway --tail=200 | grep '"/api/' | tail -n 3; }
t D13 "Gateway request logging (JSON line per request, no tokens)" "JSON lines with method, path, status, ms" c_glog 'echo "$OUT" | grep -q "\"status\"" && ! echo "$OUT" | grep -qi bearer'

# ----------------------------------------------------------------- E. Security / networking
c_direct()  { for u in "$BASE/menu" "$BASE/orders" "$APIHOST/menu"; do printf "GET %-28s -> " "$u"; curl -s -m 10 -o /dev/null -w '%{http_code}\n' "$u"; done; printf "GET %-28s -> " "$BASE/api/menu (no token)"; curl -s -m 10 -o /dev/null -w '%{http_code}\n' "$BASE/api/menu"; }
t E1 "Clients cannot reach a microservice path directly through the Ingress" "/menu /orders on both hosts = 404 (not routed); /api/menu without token = 401" c_direct '[ "$(echo "$OUT" | sed "s/.*-> //" | tr "\n" " ")" = "404 404 404 401 " ]'
c_intr()    { kubectl -n "$NS" run intruder --rm -i --restart=Never --image=busybox:1.37.0 --labels=app=intruder --command -- wget -T 6 -qO- http://menu:8083/health 2>&1 | grep -v "^If you don't see\|pod \"intruder\" deleted\|Warning\|would violate\|allowPrivilege\|unrestricted\|runAsNonRoot\|seccomp"; echo "exit=${PIPESTATUS[0]}"; }
t E2 "NetworkPolicy: a random Pod in the namespace CANNOT call the menu service" "wget: download timed out (the request is dropped by the NetworkPolicy), no JSON" c_intr 'echo "$OUT" | grep -qi "timed out" && ! echo "$OUT" | grep -q "\"status\":\"ok\""'
c_ctrl()    { echo -n "gateway Pod -> menu:   "; K exec deploy/gateway -- wget -qO- -T 6 http://menu:8083/health; echo; echo -n "order Pod   -> menu:   "; K exec deploy/order -- wget -qO- -T 6 http://menu:8083/health; echo; echo -n "gateway Pod -> login:  "; K exec deploy/gateway -- wget -qO- -T 6 http://login:8082/health; echo; }
t E3 "Positive control: allowed paths work via Kubernetes DNS (gateway->services, order->menu)" "3 x {status:ok}" c_ctrl '[ $(echo "$OUT" | grep -c "\"status\":\"ok\"") -eq 3 ]'
c_np()      { K get networkpolicy; }
t E4 "NetworkPolicies are applied" "default-deny-all + allow policies listed" c_np 'echo "$OUT" | grep -q default-deny-all && [ $(echo "$OUT" | tail -n +2 | wc -l) -ge 10 ]'
c_ibk()     { K get ingress -o jsonpath='{range .items[*].spec.rules[*].http.paths[*]}{.backend.service.name}{"\n"}{end}' | sort | uniq -c; echo "Service types:"; K get svc -o custom-columns=NAME:.metadata.name,TYPE:.spec.type --no-headers | tr -s ' ' | tr '\n' ';'; echo; }
t E5 "The Ingress exposes ONLY the gateway (frontend and all microservices are internal)" "only 'gateway' as a backend; every Service is ClusterIP" c_ibk '[ $(echo "$OUT" | grep -cE "^ *[0-9]+ ") -eq 1 ] && echo "$OUT" | grep -qE "^ *[0-9]+ gateway$" && ! echo "$OUT" | grep -qE "NodePort|LoadBalancer"'

# ----------------------------------------------------------------- F. Shared volume
c_pvc()     { kubectl get pv shared-logs-pv; K get pvc shared-logs-pvc; }
t F1 "PersistentVolume and PersistentVolumeClaim are Bound (ReadWriteMany)" "both Bound, RWX" c_pvc '[ $(echo "$OUT" | grep -c Bound) -ge 2 ] && echo "$OUT" | grep -q RWX'
c_swrite()  { W=$(K get pod -l app=order -o jsonpath='{.items[0].metadata.name}'); echo "Container A = $W"; K exec "$W" -- sh -c 'echo "verify: written by $(hostname) at $(date -u +%FT%TZ)" >> /var/log/app/shared-test.txt' && echo "written"; }
t F2 "Container A (order Pod) writes a file into the shared volume" "'written'" c_swrite 'echo "$OUT" | grep -q written'
c_sread()   { R=$(K get pod -l app=log-viewer -o jsonpath='{.items[0].metadata.name}'); echo "Container B = $R"; K exec "$R" -- cat /var/log/app/shared-test.txt; }
t F3 "Container B (a DIFFERENT Pod) reads the same file" "the line written by A" c_sread 'echo "$OUT" | grep -q "verify: written by order-"'
c_sall()    { for p in $(K get pod -l app=order -o name); do echo "$p: $(K exec $p -- tail -n1 /var/log/app/shared-test.txt)"; done; }
t F4 "BOTH order Pods see the same shared file" "identical last line from each order Pod" c_sall '[ $(echo "$OUT" | sed "s/^[^:]*: //" | sort -u | wc -l) -eq 1 ] && [ $(echo "$OUT" | wc -l) -ge 2 ]'
c_sro()     { K exec deploy/log-viewer -- sh -c 'echo x >> /var/log/app/shared-test.txt' 2>&1; }
t F5 "The reader mounts the volume read-only" "write fails: Read-only file system" c_sro 'echo "$OUT" | grep -qi "read-only"'
c_applog()  { K exec deploy/log-viewer -- sh -c 'echo "orders.log ORDER_CREATED lines: $(grep -c ORDER_CREATED /var/log/app/orders.log)"; echo "gateway-access.log lines: $(wc -l < /var/log/app/gateway-access.log)"; tail -n 2 /var/log/app/orders.log'; }
t F6 "Real application logs (order + gateway) are written to and read from the volume" "ORDER_CREATED >= 1 and gateway log lines > 0" c_applog 'echo "$OUT" | grep -qE "ORDER_CREATED lines: [1-9]" && echo "$OUT" | grep -qE "gateway-access.log lines: [1-9]"'

# ----------------------------------------------------------------- G. Resilience
c_persist() { K delete pod -l 'app in (order,log-viewer)' --wait=true >/dev/null; K rollout status deploy/order --timeout=180s >/dev/null; K rollout status deploy/log-viewer --timeout=180s >/dev/null; echo "Pods recreated:"; K get pods -l 'app in (order,log-viewer)' --no-headers | awk '{print $1, $3}'; K exec deploy/log-viewer -- cat /var/log/app/shared-test.txt; }
t G1 "Shared data survives Pod restarts" "new Pods; the file written earlier is still readable" c_persist 'echo "$OUT" | grep -q "verify: written by order-" && echo "$OUT" | grep -q Running'
c_restart() { K delete pod -l app=gateway --wait=true >/dev/null; K rollout status deploy/gateway --timeout=180s >/dev/null; for i in $(seq 1 30); do curl -s -m 5 "$BASE/api/status" | grep -q '"status":"ok"' && break; sleep 2; done; call GET /api/status | code; call GET "/api/menu/$(ITEM)" "$CUS" | grep -E "Verify Pizza|^[0-9]{3}$" | tr '\n' ' '; }
t G2 "Application keeps working after the gateway Pods are killed (and cloud data is still there)" "status 200 and the menu item created earlier still exists" c_restart 'echo "$OUT" | grep -q "^200" && echo "$OUT" | grep -q "Verify Pizza"'
c_menudown(){ K scale deploy/menu --replicas=0 >/dev/null; sleep 8; echo -n "POST order: "; call POST /api/orders "$CUS" "{\"items\":[{\"menuItemId\":\"$(ITEM)\",\"qty\":1}]}" | tr '\n' ' '; echo; echo -n "GET menu  : "; call GET /api/menu "$CUS" | tr '\n' ' '; echo; K scale deploy/menu --replicas=2 >/dev/null; K rollout status deploy/menu --timeout=180s >/dev/null; echo "menu restored"; }
t G3 "Graceful failure when the Menu service is down" "orders: 503 'Menu service unavailable'; menu via gateway: 502 JSON (no crash)" c_menudown \
 'echo "$OUT" | grep -q "Menu service unavailable" && echo "$OUT" | grep -q "Upstream service unavailable" && echo "$OUT" | grep -q "menu restored"'
c_cleanup() { call DELETE "/api/orders/$(ORD)" "$ADM" | code; call DELETE "/api/menu/$(ITEM)" "$ADM" | code; call GET "/api/menu/$(ITEM)" "$ADM" | code; }
t G4 "DELETE (CRUD): remove the test order and menu item" "200 / 200 / 404" c_cleanup '[ "$(echo "$OUT" | tr "\n" " ")" = "200 200 404 " ]'

echo "=============================================================================="
echo " SUMMARY: $PASS passed, $FAIL failed"
[ -n "$FAILED" ] && echo " FAILED TESTS:$FAILED  (see TROUBLESHOOTING in README.md)"
echo " Evidence saved to: $LOG"
echo "=============================================================================="
rm -rf "$TMP"; [ "$FAIL" -eq 0 ]
