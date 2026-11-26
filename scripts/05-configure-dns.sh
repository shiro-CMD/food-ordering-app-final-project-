#!/usr/bin/env bash
# Maps the domain names to the cluster's Ingress on THIS computer (hosts file) and checks that they resolve.
# Usage:  scripts/05-configure-dns.sh            (adds/refreshes the entries, asks for your sudo password)
#         scripts/05-configure-dns.sh --print    (only prints what it would do)
#
# Why a hosts file? "aupp.com" is a real public domain you may not own. The hosts file is "local DNS":
# it makes YOUR computer resolve aupp.com / api.aupp.com to the Ingress. For REAL public DNS see docs/FANOUT_DNS.md.
source "$(dirname "$0")/_common.sh"
need minikube; need kubectl; load_env
OS="$(uname -s)"
DRIVER="$(minikube profile list -o json 2>/dev/null | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["valid"][0]["Config"]["Driver"])' 2>/dev/null || echo docker)"

if [ "$OS" = "Linux" ] && [ "$DRIVER" = "docker" ]; then
  IP="$(minikube ip)"; NEED_TUNNEL=no                 # on Linux the Minikube node IP is reachable directly
else
  IP="127.0.0.1"; NEED_TUNNEL=yes                     # macOS / Windows + Docker driver: use "minikube tunnel"
fi
LINE="$IP $DOMAIN api.$DOMAIN"
info "OS=$OS driver=$DRIVER  ->  hosts entry:  $LINE"
[ "$NEED_TUNNEL" = yes ] && warn "macOS/Windows + Docker driver: open ANOTHER terminal and run:  minikube tunnel   (keep it running; it asks for your password)"

if [ "${1:-}" = "--print" ]; then exit 0; fi
HOSTS=/etc/hosts
info "Updating $HOSTS (sudo)"
sudo sh -c "grep -v '# food-ordering' $HOSTS > /tmp/hosts.new; echo '$LINE # food-ordering' >> /tmp/hosts.new; cat /tmp/hosts.new > $HOSTS"
if [ "$OS" = "Darwin" ]; then sudo dscacheutil -flushcache || true; sudo killall -HUP mDNSResponder || true; fi

info "DNS resolution check"
python3 - <<PY
import socket
for h in ("$DOMAIN", "api.$DOMAIN"):
    print(f"  {h:<16} -> {socket.gethostbyname(h)}")
PY
info "HTTP check through the domain (needs 'minikube tunnel' on macOS/Windows)"
curl -s -m 10 -o /dev/null -w "  http://$DOMAIN/            -> HTTP %{http_code}\n" "http://$DOMAIN/" || warn "not reachable yet (is minikube tunnel running?)"
curl -s -m 10 "http://$DOMAIN/api/status" ; echo
