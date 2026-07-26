# Deployment

CI runs on every pull request; CD runs on every merge to `main`. The app ships as a
Docker image built from `output: 'standalone'`, published to GitHub Container Registry,
and pulled by a VPS that runs it behind a reverse proxy.

```
PR ──▶ CI (lint · typecheck · tests · build · migrations · audit)
                                │ all green
merge to main ──▶ Deploy
                    ├─ build image ──▶ ghcr.io/<owner>/<repo>:sha-<short>  (+ :latest)
                    ├─ supabase db push  (production schema)
                    └─ ssh VPS ──▶ deploy.sh ──▶ health check
                                                  ├─ ok    → done
                                                  └─ fail  → auto-rollback to previous image
```

## 1. GitHub secrets

`Settings → Secrets and variables → Actions → Secrets`.

| Secret | Used by | How to get it |
| --- | --- | --- |
| `NEXT_PUBLIC_SUPABASE_URL` | image build | Supabase dashboard → Project Settings → API |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | image build | same page |
| `SUPABASE_ACCESS_TOKEN` | migrations | https://supabase.com/dashboard/account/tokens |
| `SUPABASE_PROJECT_REF` | migrations | the `abcdefgh…` id in the project URL |
| `SUPABASE_DB_PASSWORD` | migrations | Project Settings → Database → password |
| `VPS_HOST` | deploy | server IP or hostname |
| `VPS_USER` | deploy | the deploy user (not `root`) |
| `VPS_SSH_KEY` | deploy | **private** key of the deploy keypair, whole PEM including header/footer |
| `VPS_SSH_KNOWN_HOSTS` | deploy | `ssh-keyscan -p 22 <host>` run from a machine you trust |
| `GHCR_PULL_TOKEN` | deploy | classic PAT with `read:packages`; only needed while the package is private |

The two `NEXT_PUBLIC_*` values are not really secret — they are shipped to every browser.
They live in Secrets purely so setup is one list instead of two.

## 2. GitHub variables

`Settings → Secrets and variables → Actions → Variables`. All optional.

| Variable | Default | Meaning |
| --- | --- | --- |
| `VPS_SSH_PORT` | `22` | SSH port |
| `VPS_APP_DIR` | `/opt/smacznego` | where compose files live on the server |
| `PUBLIC_URL` | — | e.g. `https://smacznego.pl`; when set, the deploy also smoke-tests the public URL |

## 3. One-time VPS setup

Docker Engine with the Compose plugin, plus a non-root user in the `docker` group:

```bash
# as root, once
adduser --disabled-password --gecos '' deploy
usermod -aG docker deploy
mkdir -p /opt/smacznego && chown deploy:deploy /opt/smacznego
```

Add the deploy public key to `/home/deploy/.ssh/authorized_keys`, then create the two
env files as the `deploy` user. Neither is ever overwritten by CI.

`/opt/smacznego/.env` — read by Compose itself. `deploy.sh` rewrites `IMAGE` on every
release, so the initial value only has to be syntactically valid:

```ini
IMAGE=ghcr.io/<owner>/<repo>:latest
APP_PORT=3000
```

`/opt/smacznego/.env.app` — runtime environment for the container, `chmod 600`:

```ini
NEXT_PUBLIC_SUPABASE_URL=https://<ref>.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=<anon key>
SUPABASE_SERVICE_ROLE_KEY=<service role key>
ADMIN_PASSCODE=<staff passcode>
COURIER_PASSCODE=<courier passcode>
AUTH_SECRET=<long random string>
DEEPL_API_KEY=<optional, admin auto-translate>
```

> `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_ANON_KEY` appear both here and as
> build args. The server-side Supabase client reads them at request time, so they must be
> present at runtime too — and they must be the **same values** used at build time, or the
> CSP baked into the image will block the very host the app talks to.

`AUTH_SECRET` is the only revocation mechanism for admin/courier sessions: rotating it and
restarting logs everyone out (see `README.md`).

The container binds to `127.0.0.1:3000`, so put a TLS-terminating reverse proxy in front:

```nginx
server {
  listen 443 ssl http2;
  server_name smacznego.pl;
  # ssl_certificate ... (certbot)

  client_max_body_size 6m;   # dish photo uploads are capped at 5 MB by next.config.ts

  location / {
    proxy_pass http://127.0.0.1:3000;
    proxy_http_version 1.1;
    proxy_set_header Host              $host;
    proxy_set_header X-Real-IP         $remote_addr;
    proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;

    # the admin/courier board streams order events over SSE
    proxy_set_header Connection '';
    proxy_buffering off;
    proxy_read_timeout 1h;
  }
}
```

## 4. Branch protection

`Settings → Branches → add rule for main`: require pull requests, and require the
`Lint`, `Type check`, `Unit tests`, `Build`, `Supabase migrations` and
`Dependency audit` checks to pass. Without this the quality gates are advisory only.

## 5. What a deploy does

1. Builds `ghcr.io/<owner>/<repo>:sha-<short>` and re-tags it `:latest`.
2. Runs `supabase db push` against production — schema goes first so the new image
   never meets an older schema.
3. Copies `deploy/docker-compose.yml` and `deploy/deploy.sh` to the server and runs
   `deploy.sh <image>`, which pulls, restarts, waits for `/api/health`, then fetches
   `/pl/menu` to prove the app can actually reach Supabase.
4. If either check fails, `deploy.sh` puts the previous image back and exits non-zero,
   so the run shows up red even though the site is back up.

Adding required reviewers to the `production` environment turns step 2 onward into a
manual approval gate.

## 6. Rolling back

Actions → **Rollback** → Run workflow → enter a tag such as `sha-1a2b3c4`.

Published tags are listed under the repository's Packages tab, or:

```bash
gh api /user/packages/container/<package-name>/versions \
  --jq '.[].metadata.container.tags'
```

Migrations are **not** reverted — `supabase db push` only rolls forward. Rolling the app
back is safe only while the newer schema is still backwards compatible with the older
image; otherwise write a new migration that undoes the change and deploy forward.

## 7. Reproducing the image locally

```bash
docker build \
  --build-arg NEXT_PUBLIC_SUPABASE_URL=http://host.docker.internal:54321 \
  --build-arg NEXT_PUBLIC_SUPABASE_ANON_KEY=<local anon key> \
  -t smacznego:local .

docker run --rm -p 3000:3000 --env-file .env.local smacznego:local
```

## 8. Troubleshooting

| Symptom | Cause |
| --- | --- |
| Dish photos 404 / blocked, Realtime silent in prod | image built with the wrong `NEXT_PUBLIC_SUPABASE_URL` — the CSP and the `next/image` allowlist are baked at build time. Rebuild, don't patch the server. |
| `deploy.sh` reports "no previous image to roll back to" | first ever deploy, or `.env` was hand-edited. Fix `.env.app`, rerun the workflow. |
| Deploy fails at `docker compose pull` | package is private and `GHCR_PULL_TOKEN` is missing or expired. |
| `Host key verification failed` | `VPS_SSH_KNOWN_HOSTS` is stale — re-run `ssh-keyscan` after a server rebuild. |
| Dependency audit job shows high advisories but passes | intended: the gate blocks on `critical`. `next@16` pins vulnerable `postcss`/`sharp` transitively and npm's only "fix" is downgrading to `next@9`. Raise the threshold in `ci.yml` once upstream patches. |
| `npm ci` fails with `Missing: @emnapi/… from lock file` | the lock was regenerated by an npm older than the one on the runners, which drops `sharp`'s wasm-fallback branch that Linux resolves. Regenerate with a matching npm: `docker run --rm -v "$PWD":/w -w /w node:24-alpine npm install --package-lock-only --ignore-scripts`. Every CI job runs `npm ci`, so this always surfaces on the PR, never in production. |
| Lint fails on a file you didn't touch | you fixed a violation that is still listed in `eslint-suppressions.json`. Run `npm run lint:prune` and commit. |
