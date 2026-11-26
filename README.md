# AUPP Food Ordering - Kubernetes Final Project (Fall 2026)

A microservices food-ordering application deployed on **Kubernetes (Minikube)** with an **API Gateway**, a **cloud database (MongoDB Atlas)**,
**Fanout DNS / hostname routing through an Ingress**, **shared persistent storage**, and **NetworkPolicies**. Kubernetes resources are plain YAML (no Helm, no Docker Compose).

```
Browser --(aupp.com / api.aupp.com)--> Ingress --ALL requests--> API GATEWAY --/--------------> frontend (web page, internal)
                                                                         --/api/register -> registration --\
                                                                         --/api/login ----> login ---------+--> MongoDB Atlas (cloud)
                                                                         --/api/menu -----> menu -----------+
                                                                         --/api/orders ---> order (x2) -----/
                               shared PVC (ReadWriteMany): order + gateway write logs  <--  log-viewer Pod reads
```
Diagrams: `docs/diagrams/*.png`.

## 0. Things only YOU can do (everything else is in this repository)
| # | Task | Where |
|---|---|---|
| 1 | Create a MongoDB Atlas cluster + user, allow your IP, copy the connection string | `docs/ATLAS_SETUP.md` |
| 2 | `cp .env.example .env` and fill in `MONGO_URI`, `JWT_SECRET`, `ADMIN_KEY` | `.env` |
| 3 | Install Docker Desktop, `minikube`, `kubectl` | `scripts/00-prereqs.sh` |
| 4 | Let the script add `aupp.com` to your hosts file (sudo password) and keep `minikube tunnel` open (macOS/Windows) | `scripts/05-configure-dns.sh`, `docs/FANOUT_DNS.md` |
| 5 | Take the screenshots: `./scripts/08-screenshot-helper.sh` guides you (27 terminal shots, clean + named); 8 browser/Atlas shots by hand | `screenshots/CAPTURE_GUIDE.md` |
| 6 | Fill team names/contributions, then `python3 report/insert_screenshots.py` puts every screenshot in its section | `report/` |

> Commands below are for **macOS** (your zip contained a `__MACOSX` folder). Linux works the same; Windows: use Git Bash/WSL2 - tell me if you need a Windows variant.

## 1. Quick start (7 commands)
```bash
cd "midterm food ordering 2"                 # project root (this folder)
cp .env.example .env && open -e .env         # <- paste your Atlas MONGO_URI, set JWT_SECRET and ADMIN_KEY
./scripts/00-prereqs.sh                      # tools installed? Docker running?
./scripts/01-start-minikube.sh               # Minikube + Calico (NetworkPolicy) + ingress addon
./scripts/02-build-images.sh                 # builds 6 images inside Minikube's Docker
./scripts/03-create-secrets.sh               # .env -> Kubernetes Secret app-secrets
./scripts/04-deploy.sh                       # kubectl apply -f every YAML, waits for rollouts
./scripts/05-configure-dns.sh                # aupp.com -> hosts file   (+ run `minikube tunnel` in another terminal on macOS)
./scripts/06-verify.sh                       # 42 tests with objective/command/expected/actual/PASS-FAIL -> evidence/
./scripts/08-screenshot-helper.sh            # guided, clean, correctly named screenshots (add --auto on macOS)
pip3 install python-docx pillow && python3 report/insert_screenshots.py   # screenshots -> report
```
Open <http://aupp.com> in the browser. Register an **Admin** (use your `ADMIN_KEY`) and a **Customer**; admin adds menu items, customer orders.
Extra demo for screenshots: `./scripts/07-shared-volume-demo.sh`. Remove everything: `./scripts/99-teardown.sh [--all]`.

## 2. The exact commands (what the scripts run) - brief items 9.1 - 9.14
| # | Step | Command |
|---|---|---|
| 1 | Start Minikube | `minikube start --driver=docker --cpus=2 --memory=4096 --cni=calico` |
| 2 | Addons | `minikube addons enable ingress` and `minikube addons enable storage-provisioner` |
| 3 | Build images | `eval $(minikube docker-env)` then `docker build -t food-ordering/<svc>:1.0.0 ./<svc>` for gateway, registration, login, menu, order, frontend |
| 4 | Load images | not needed (built inside Minikube). If built elsewhere: `minikube image load food-ordering/<svc>:1.0.0` |
| 5 | Apply YAML | `kubectl apply -f k8s/namespace.yaml -f k8s/configmap.yaml` -> `-f k8s/secrets.local.yaml` -> `-f k8s/storage/` -> `-f k8s/services/ -f k8s/gateway/gateway-service.yaml` -> `-f k8s/deployments/ -f k8s/gateway/gateway-deployment.yaml` -> `-f k8s/networking/` -> `-f k8s/ingress/` |
| 6 | Pods | `kubectl -n food-ordering get pods -o wide` |
| 7 | Services | `kubectl -n food-ordering get svc` |
| 8 | Deployments | `kubectl -n food-ordering get deploy` |
| 9 | Ingress | `kubectl -n food-ordering get ingress` and `kubectl -n food-ordering describe ingress food-ordering-fanout` |
| 10 | Test gateway | `curl -i http://aupp.com/api/status` |
| 11 | Test cloud DB | `kubectl -n food-ordering logs deploy/menu \| grep "MongoDB connected"` and `curl http://aupp.com/api/status` (each service's `/ready` = DB connected) |
| 12 | Test shared volume | `./scripts/07-shared-volume-demo.sh` |
| 13 | Use the domain | `curl -i http://aupp.com/` (UI) and `curl -i http://api.aupp.com/api/status` |
| 14 | Troubleshoot | section 6 below |

## 3. How each requirement of the brief is met
| Brief section | Where / how |
|---|---|
| 2. Kubernetes deployment (YAML only, ConfigMap, Secret, probes, resources, replicas, Ingress) | `k8s/` - `namespace.yaml`, `configmap.yaml`, `secrets.yaml` (template), `deployments/`, `services/`, `ingress/`, `storage/`, `networking/`, `gateway/` |
| 3. API Gateway (ALL client requests through it, routing, CORS, errors, logging, health, internal-only backends) | `gateway/index.js`, `k8s/gateway/`, `k8s/ingress/ingress.yaml` (the Ingress has **one** backend: the gateway, even for the web page); backends + frontend are `ClusterIP` + NetworkPolicy |
| 4. Cloud database, secrets, env vars, no DB container | `*/db.js`, `k8s/secrets.yaml`, `scripts/03-create-secrets.sh`, `docs/ATLAS_SETUP.md`; test C1-C4 |
| 5. Fanout DNS, domain, hostname routing | `k8s/ingress/ingress.yaml` (hosts `aupp.com`, `api.aupp.com`), `scripts/05-configure-dns.sh`, `docs/FANOUT_DNS.md`; tests B1-B4, E5. Optional path-fanout Ingress: `k8s/ingress/alternatives/` |
| 6. Shared storage (PV/PVC, RWX, A writes / B reads, persistence) | `k8s/storage/`, `k8s/deployments/log-viewer.yaml`, order + gateway mounts, `scripts/07-shared-volume-demo.sh`; tests F1-F6, G1 |
| 7. Networking & security (DNS discovery, NetworkPolicy, only gateway/ingress exposed) | `k8s/networking/*`, `k8s/services/*`; tests A3, E1-E5 |
| 8. Application works (CRUD, failures handled) | `tests/` + `scripts/06-verify.sh` D1-D13, G2-G4 |
| 10. Testing checklist | `docs/TEST_CHECKLIST.md`, `scripts/06-verify.sh`, `evidence/` |
| 11. Report | `report/Final_Project_Report.docx` |
| 12. Screenshots | `screenshots/` + `screenshots/CAPTURE_GUIDE.md` |
| 14. Rubric evaluation | `FINAL_EVALUATION.md`; check against the professor's 7 guidelines: `docs/ALIGNMENT_CHECK.md` |

## 4. Architecture notes
* **Services** (all Node.js/Express): `gateway` (JWT + role rules, proxy), `registration`, `login`, `menu`, `order`; plus `frontend` (static UI on Nginx).
* **Original business logic is preserved**: routes and the gateway permission table are unchanged (see `docs/CHANGES.md`).
* **Nginx load balancer -> Kubernetes Service**: the old Nginx upstream pool for the two order instances is replaced by the `order` Service (2 replicas, round-robin). The `X-Served-By` header still shows which Pod answered.
* **Probes**: liveness `/health` (process alive, independent of the DB); readiness `/ready` (DB connected). While the DB is unreachable a Pod stays Running but not Ready and the API answers 503.
* **Shared logs**: order Pods write `orders.log`, gateway Pods write `gateway-access.log` into the PVC; the `log-viewer` Pod mounts the same claim read-only. The PV is a `hostPath` on the Minikube node (`/data/food-ordering/logs`, kept across `minikube stop/start`).
* **Security**: non-root containers, read-only root file systems, all capabilities dropped, default-deny NetworkPolicies, secrets only via Kubernetes Secret, tokens/query strings never logged.
* **Single entry point**: the Ingress sends every request (web page and API) to the gateway. The gateway proxies `/api/*` to the four services and everything else to the internal `frontend` Service. Nothing else is exposed.
* **Original AWS/Compose files are intentionally NOT included**: they contained a MongoDB container, which the guidelines forbid. They are still in your original zip.

## 5. Project layout
```
k8s/            namespace, configmap, secrets template, deployments/, services/, ingress/, storage/, networking/, gateway/
scripts/        00..08 + 99: deployment, verification and screenshot-helper scripts
gateway/ registration/ login/ menu/ order/ frontend/   application code + Dockerfiles
docs/           ATLAS_SETUP, FANOUT_DNS, TEST_CHECKLIST, CHANGES, diagrams/
evidence/       test outputs (local application tests included; cluster verification is written here when YOU run scripts/06-verify.sh)
screenshots/    9 folders + CAPTURE_GUIDE.md
report/         Final_Project_Report.docx + insert_screenshots.py (adds your screenshots)
tests/          local-integration.js + run-local.sh (optional developer test, needs a local MongoDB; NOT part of the deployment)
```

## 6. Troubleshooting
| Symptom | Likely cause | Fix |
|---|---|---|
| Pods `Running` but `0/1` Ready; `/api/status` shows `down`/`not-ready` | Cannot reach Atlas | `kubectl -n food-ordering logs deploy/menu` - look for the *redacted* error. Atlas **Network Access** must include your public IP (or `0.0.0.0/0` for the course). Check user/password, URL-encode special characters, database name in the URI |
| Log says `MONGO_URI is not set` / CrashLoopBackOff | Secret missing | Run `scripts/03-create-secrets.sh`, then `kubectl -n food-ordering rollout restart deploy` |
| Log: `querySrv ENOTFOUND` / `ECONNREFUSED` for `_mongodb._tcp...` | DNS/egress | Check internet; NetworkPolicy `40-allow-cloud-database` allows TCP 27015-27017 only |
| `ImagePullBackOff` / `ErrImageNeverPull` | Images not inside Minikube | Run `scripts/02-build-images.sh` (it uses `minikube docker-env`) in the same terminal session type; verify with `eval $(minikube docker-env); docker images \| grep food-ordering` |
| `curl http://aupp.com` hangs / connection refused | macOS/Windows needs the tunnel | `minikube tunnel` in a second terminal; confirm `/etc/hosts` has `127.0.0.1 aupp.com api.aupp.com`; re-run `05-configure-dns.sh` |
| `curl: Could not resolve host: aupp.com` | hosts entry missing / DNS cache | `./scripts/05-configure-dns.sh`; macOS: `sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder` |
| Ingress has no ADDRESS / `404 default backend` | Ingress controller not ready or host mismatch (the host must be exactly `aupp.com` or `api.aupp.com`) | `kubectl -n ingress-nginx get pods`; use exactly `aupp.com` as Host; `kubectl -n food-ordering describe ingress food-ordering-fanout` |
| Test E2 (NetworkPolicy) FAILS | CNI does not enforce policies | Minikube must be created with `--cni=calico`: `minikube delete` then `scripts/01-start-minikube.sh` |
| Pods can't write logs (`Cannot write /var/log/app/...`) | Volume permissions | The `fix-log-permissions` init container sets them; `kubectl -n food-ordering describe pod -l app=order`; check PVC is `Bound` |
| PVC stuck `Pending` | PV not created / class mismatch | `kubectl apply -f k8s/storage/`; `kubectl get pv,pvc` (class `shared-logs`) |
| `register ADMIN` returns 403 | wrong admin key | Use the `ADMIN_KEY` from your `.env` (the Secret was created from it) |
| Changed `.env` but nothing changes | Secret not refreshed | `scripts/03-create-secrets.sh && kubectl -n food-ordering rollout restart deploy` |
| `minikube start` fails with Docker errors | Docker Desktop not running / low resources | Start Docker Desktop; give it >= 4 GB RAM / 2 CPUs |
| Minikube ingress addon "port 80 in use" | Another process on :80 | Stop it, or use `minikube service`-free access via `kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8080:80` and `http://aupp.com:8080` |

Useful: `kubectl -n food-ordering get events --sort-by=.lastTimestamp | tail -20`, `kubectl -n food-ordering logs deploy/<name>`, `kubectl -n food-ordering describe pod <pod>`.

## 7. Honest status
What was verified when this package was produced, and what must still be verified on your machine, is listed in **`FINAL_EVALUATION.md`**.
