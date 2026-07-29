# Shared Caddy + namespaced domains — rename plan (option A)

One reverse proxy, `ghiath-caddy`, fronts both instances. You chose the full
rename: the household instance moves to `*.personal.ghiath.id`, the engineering
instance is `*.work.ghiath.id`. Safe because no device has synced yet, so there
are no LiveSync/ntfy clients to re-pair.

A is a rename, not just a proxy edit. It touches **three** production files, all
reversibly, none destructively:

1. `~/ghiath/caddy/Caddyfile`  — the site blocks (below)
2. `~/ghiath/.env`             — three hostnames the personal services advertise
3. a graceful reload + a recreate of the two personal containers that read them

Nothing loses data; the personal CouchDB, Qdrant, vaults and n8n workflows are
bind-mounted and untouched. Do the steps in order.

---

## 1. `~/ghiath/caddy/Caddyfile`

```diff
 ghiath.id            { respond "hello world" }
 hermes.ghiath.id     { reverse_proxy host.docker.internal:8642 }
-n8n.ghiath.id        { reverse_proxy n8n:5678 }
-couch.ghiath.id      { reverse_proxy couchdb:5984 }
-ntfy.ghiath.id       { reverse_proxy ntfy:80 }
+
+# --- personal (household) instance -----------------------------------------
+couch.personal.ghiath.id  { reverse_proxy couchdb:5984 }
+n8n.personal.ghiath.id    { reverse_proxy n8n:5678 }
+ntfy.personal.ghiath.id   { reverse_proxy ntfy:80 }
+
+# --- work (engineering) instance -------------------------------------------
+# Resolve on ghiath_default via the unique work-* aliases the work stack joins
+# with (see ~/ippang/_instance/docker-compose.yml).
+couch.work.ghiath.id      { reverse_proxy work-couchdb:5984 }
+n8n.work.ghiath.id        { reverse_proxy work-n8n:5679 }
+ntfy.work.ghiath.id       { reverse_proxy work-ntfy:80 }

 # keirouter is the shared resource - one unqualified name, unchanged.
 router.ghiath.id     { ... reverse_proxy keirouter:20180 }
```

`hermes.ghiath.id` and `router.ghiath.id` stay as-is.

## 2. `~/ghiath/.env` — personal services advertise their own hostname

Currently live:

```
N8N_HOST=n8n.ghiath.id
N8N_WEBHOOK_URL=https://n8n.ghiath.id/
NTFY_BASE_URL=https://ntfy.ghiath.id
```

n8n pins login cookies to `N8N_HOST` (with `N8N_SECURE_COOKIE=true`, a host
mismatch causes a login loop), and generates webhook URLs from
`N8N_WEBHOOK_URL`. ntfy builds notification links from `NTFY_BASE_URL`. So move
all three:

```diff
-N8N_HOST=n8n.ghiath.id
-N8N_WEBHOOK_URL=https://n8n.ghiath.id/
-NTFY_BASE_URL=https://ntfy.ghiath.id
+N8N_HOST=n8n.personal.ghiath.id
+N8N_WEBHOOK_URL=https://n8n.personal.ghiath.id/
+NTFY_BASE_URL=https://ntfy.personal.ghiath.id
```

## 3. DNS (Cloudflare, ghiath.id zone)

Add six A records → `43.159.42.70`, and retire the three bare names once the
new ones resolve:

```
couch.personal.ghiath.id  A  43.159.42.70
n8n.personal.ghiath.id    A  43.159.42.70
ntfy.personal.ghiath.id   A  43.159.42.70
couch.work.ghiath.id      A  43.159.42.70
n8n.work.ghiath.id        A  43.159.42.70
ntfy.work.ghiath.id       A  43.159.42.70
# delete after cutover: couch.ghiath.id, n8n.ghiath.id, ntfy.ghiath.id
```

Wait for propagation (`dig +short couch.personal.ghiath.id` returns the IP)
BEFORE the Caddy reload, or Let's Encrypt issuance fails and rate-limits.

---

## Apply — validate, reload, recreate (never a full restart)

```bash
cd ~/ghiath
cp caddy/Caddyfile caddy/Caddyfile.pre-rename        # rollback point
cp .env            .env.pre-rename                    # rollback point

$EDITOR caddy/Caddyfile     # step 1 diff
$EDITOR .env                # step 2 diff

# a) validate the Caddyfile inside the running container before it goes live
sudo docker exec ghiath-caddy caddy validate --config /etc/caddy/Caddyfile

# b) graceful reload - personal sites keep serving; the new certs issue
sudo docker exec ghiath-caddy caddy reload --config /etc/caddy/Caddyfile

# c) recreate ONLY the two personal containers that read the changed .env.
#    Data is bind-mounted, so this is a config refresh, not a reset. It does NOT
#    touch couchdb, qdrant, keirouter, caddy, or the livesync-bridge.
sudo docker compose up -d n8n ntfy

# d) watch the new certs land
sudo docker logs --tail 40 ghiath-caddy
```

Verify:

```bash
curl -sI https://couch.personal.ghiath.id | head -1     # 200/401 = proxied + cert OK
curl -sI https://n8n.personal.ghiath.id   | head -1
```

Only after the personal names are confirmed working, bring up the work stack
(`~/ippang/_instance` → `./scripts/provision.sh`) and the `*.work.` blocks start
resolving to it.

## Rollback

```bash
cd ~/ghiath
cp caddy/Caddyfile.pre-rename caddy/Caddyfile
cp .env.pre-rename .env
sudo docker exec ghiath-caddy caddy reload --config /etc/caddy/Caddyfile
sudo docker compose up -d n8n ntfy
```

Every step is a file swap plus a reload. No container is ever deleted, no volume
is ever removed, and the work stack is entirely independent of this rename.
