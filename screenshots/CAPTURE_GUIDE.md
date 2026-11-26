# Screenshot guide  (marks are deducted for blurry, illegible or badly organised screenshots)

Real screenshots can only be taken on **your** machine. I did not generate fake ones; the only images already present are the architecture diagrams in `01-project-architecture/`.

## Quality rules (follow all of them)
1. **Font 16-18 pt** in the terminal, window about **110 columns x 40 rows** (the helper resizes it for you). No tiny text, no wrapped lines.
2. **Capture the whole window** (Cmd+Shift+4, then **Space**, then click the Terminal window) so the command and the full result are visible. Never crop the command line.
3. **Retina / full resolution**: do not shrink the picture. The report tool warns about images narrower than 900 px.
4. Light background + dark text (or the reverse) with high contrast. `clear` before each capture. Close notifications.
5. **Never show** `.env`, passwords, the Atlas connection string, or `kubectl get secret -o yaml`. In Atlas pages hide the password / IP if shown.
6. One topic per screenshot; keep the **file names and folders exactly as listed** (the report tool finds them by name).
7. Only screenshot **passing** results. If something fails, fix it (README -> Troubleshooting) and capture again.

## Step A - while the setup scripts run (take these as they happen)
| Folder | File | When |
|---|---|---|
| 02-kubernetes-deployment | `01-minikube-start.png` | end of `./scripts/01-start-minikube.sh` (node Ready, addons enabled) |
| 02-kubernetes-deployment | `02-images-built.png` | end of `./scripts/02-build-images.sh` (6 `food-ordering/*:1.0.0` images) |
| 02-kubernetes-deployment | `03-apply-yaml.png` | `./scripts/04-deploy.sh` (all `created` lines + rollouts) |

## Step B - guided terminal screenshots (27)  ->  `./scripts/08-screenshot-helper.sh`
Run it after `06-verify.sh` passed. It shows a title screen, clears the terminal, prints only `$ command` + output (compact, no wrapping), waits for your screenshot (or captures automatically with `--auto` on macOS) and tells you the file name. `--list` prints all names; `./scripts/08-screenshot-helper.sh 12` restarts at step 12 to redo one.
It produces: `03-pods-and-services/01..05`, `02-kubernetes-deployment/04`, `04-api-gateway/01..07`, `05-cloud-database/02,03,05`, `06-fanout-dns/01,02,04,05`, `07-shared-volumes/01,02,04,05`, `09-testing/01,02,05`.

## Step C - by hand (browser / web consoles) (8)
| Folder | File | What to show |
|---|---|---|
| 05-cloud-database | `01-atlas-cluster.png` | Atlas console: your cluster + Network Access page |
| 05-cloud-database | `04-atlas-collections.png` | Atlas -> Browse Collections -> `foodapp` with `users`, `menuitems`, `orders` (after using the app) |
| 06-fanout-dns | `03-ui-through-domain.png` | browser at `http://aupp.com` (address bar visible, green "all services up" pill) |
| 08-application-functionality | `01-login-page.png` | login/register page |
| 08-application-functionality | `02-admin-menu.png` | Admin: menu list + add/edit form |
| 08-application-functionality | `03-customer-order.png` | Customer: cart + "Order placed!" |
| 08-application-functionality | `04-admin-orders.png` | Admin: all orders, status changed |
| 07-shared-volumes | `03-read-only.png` | optional: if the write-read screenshot cut off the read-only error, capture it again alone |
Also from the verify output (scroll `evidence/verification-*.txt` or re-run the lines): `08-application-functionality/05-pod-restart.png` (test G2), `08-application-functionality/06-menu-down.png` (test G3), `09-testing/03-verify-C-D.png`, `09-testing/04-verify-E-F-G.png` (use `less` and a large window so objective / command / expected / actual / PASS are all readable).

## Step D - put them in the report automatically
```bash
pip3 install python-docx pillow
python3 report/insert_screenshots.py      # -> report/Final_Project_Report_with_screenshots.docx
```
It replaces each orange "[ INSERT SCREENSHOT ]" box with the picture (full text width, caption), lists any file still missing, and warns about low-resolution images.
Finally open the Word file, fill in names / contributions, and copy it into the university template. Check every page: each picture sharp and readable, in the right section.
