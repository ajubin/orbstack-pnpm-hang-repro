# `pnpm install` hangs silently inside `docker build` — observed only on a corporate network

This repo documents a hang we observed when running `pnpm install` as a `RUN` step in `docker build` with OrbStack on a corporate network (LCL, Crédit Agricole — behind a Fortinet MITM HTTPS proxy, using a private Artifactory registry). It is **not a universal OrbStack / pnpm bug**: on a personal / home network the same Dockerfile completes in a couple of seconds. See [§ Environment where the hang does NOT reproduce](#environment-where-the-hang-does-not-reproduce).

## TL;DR

In the environment where we saw it, `pnpm install` inside `docker build` stalls at:

```
Progress: resolved 462, reused 0, downloaded 0, added 0
```

and never progresses. The process is not crashed — it's waiting. No errors, no timeouts. The exact same commands via `docker run` succeed in ~20 s. `curl` and `node https.get` to the same URLs from inside a `docker build` layer work in under 2 s. Maven sequential HTTP/1.1 downloads to the same Artifactory also work.

**Most plausible root cause:** interaction between pnpm 10's HTTP client (`undici`, keep-alive + connection pooling + concurrent HTTP/2 streams) and the corporate proxy when the traffic originates from the BuildKit/build sandbox's network namespace. One-shot clients that open a fresh socket per request (curl, `https.get`) are unaffected; clients that reuse connections aggressively (pnpm 10, npm CLI) block silently.

The bug very likely requires **all three** of: corporate proxy in the loop, private registry (or anything changing the TLS/proxy handshake path vs. public npm), and docker-build-time networking. Removing any one of those appears to fix it.

## Environment where the hang DID reproduce

- macOS (arm64) with OrbStack
- LCL corporate network, behind a Fortinet proxy (`HTTP_PROXY=…:8080`, MITM HTTPS with a corporate CA)
- Private Artifactory npm mirror (`registry.saas.cagip.group.gca/artifactory/api/npm/npm-remote-js`)
- `docker-remote.registry.saas.cagip.group.gca/node:22-alpine` as base image
- pnpm 10 (via Corepack)
- `docker build` (either BuildKit or legacy builder) — `docker run` never hangs

## Reproduce (only reliable on the corporate-network setup above)

```bash
git clone <this-repo>
cd orbstack-pnpm-hang-repro

docker build -t hang-repro -f Dockerfile.hang .
# Expected on LCL corporate network: hangs at "resolved N, downloaded 0"
# Expected on a personal network: completes in ~2 s
```

Compare with `docker run`, which always succeeds:

```bash
docker run --rm -e CI=true -v "$PWD":/app -w /app node:22-alpine \
  sh -c 'corepack enable && pnpm install'
```

## What we tried that did NOT fix the hang

Still hangs at `resolved N, downloaded 0`:

- `--network-concurrency=1` / `=8` on `pnpm install` (the workaround suggested in [docker/desktop-feedback#260](https://github.com/docker/desktop-feedback/issues/260))
- `docker build --network=host`
- Legacy builder (`DOCKER_BUILDKIT=0 COMPOSE_DOCKER_CLI_BUILD=0`)
- `ENV CI=true`, `ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0`
- `--store-dir=/tmp/pnpm-store --package-import-method=copy` (rules out overlay-fs / hardlink issues — pnpm is stuck *before* any tarball is written)
- Updating OrbStack to the latest version

## What does NOT hang (even on the corporate network)

Same build context, same base image, same registry URL:

- `curl <tarball-url>` inside `docker build` — completes in ~2 s
- `node -e "https.get(<tarball-url>, ...)"` inside `docker build` — completes in ~2 s
- Maven HTTP downloads (sequential HTTP/1.1) — hundreds of POMs, no issue
- `pnpm install` via `docker run` of the same image — ~20 s

## What fails differently (not hang)

Inside `docker build` on the corporate network:

- `npm install -g pnpm@6.35.1` takes ~70 s then fails with `SELF_SIGNED_CERT_IN_CHAIN` (even with `NODE_TLS_REJECT_UNAUTHORIZED=0`, because the npm CLI uses its own TLS config — needs `npm config set strict-ssl false`).
- With `strict-ssl=false`, pnpm 6 (node-fetch) does fire requests, but hits `ERR_INVALID_THIS` (Node 22 × pnpm 6 incompat). **It does not hang** — it fails loudly and retries. This was our strongest hint that the silent hang is specific to pnpm 10's undici-based client.

## Hypothesis

The corporate proxy, OrbStack's build-time network sandbox, and undici's keep-alive/HTTP-2 agent pool interact badly. Concretely:

- `undici` opens a connection, negotiates TLS through the proxy, then tries to multiplex many requests on the same socket.
- Something about that pattern — a proxy idle timeout, a conntrack table in OrbStack's build namespace, a TLS renegotiation, an HTTP/2 frame the proxy doesn't expect — causes the socket to be silently half-closed or black-holed.
- pnpm never sees an error, never retries (no `fetch-timeout` hit in our observations), and waits forever.

One-shot clients (curl, `https.get`) don't exercise keep-alive/pool/multiplex, so they don't trigger the bad path.

## Environment where the hang does NOT reproduce

Tested by a colleague on a **personal** Mac (home network, no corporate proxy, public `registry.npmjs.org`):

### System
- macOS 26.3.1 (25D771280a)
- MacBook Pro (M1 Pro, 32 GB RAM)
- OrbStack 2.1.1 (2010100)
- Docker 29.4.0 (BuildKit enabled)

### Container
- `node:22-alpine`
- pnpm 10.33.1 (via Corepack)

### Results (all succeed)
| Scenario | Time |
|---|---|
| `docker build` (default) | 2.5 s |
| `docker run` | 2.9 s |
| `docker build --network=host` | 3.0 s |
| Legacy builder (`DOCKER_BUILDKIT=0`) | 2.8 s |
| `--network-concurrency=1` | 19.4 s |

This isolates the hang to the **corporate-network conditions** described above, not OrbStack or pnpm in isolation.

## Known related issues

- [pnpm/pnpm#7735](https://github.com/pnpm/pnpm/issues/7735) — "Stuck after resolving packages"
- [pnpm/pnpm#8370](https://github.com/pnpm/pnpm/issues/8370) — "pnpm install hangs indefinitely"
- [docker/desktop-feedback#260](https://github.com/docker/desktop-feedback/issues/260) — Docker Sandbox + pnpm network concurrency
- [pnpm/pnpm#4739](https://github.com/pnpm/pnpm/issues/4739) — "pnpm install stuck for ~2 minutes"
- [pnpm discussions#9182](https://github.com/orgs/pnpm/discussions/9182)

## Possible next steps

- `strace` pnpm inside `docker build` on the corporate network to see the exact syscall that blocks (expected: `poll`/`epoll_wait` on a socket that never wakes).
- Tcpdump from inside the build container to see if packets are being silently dropped by the proxy at some point during the TLS / HTTP/2 handshake.
- Build a targeted reproducer against a **public** HTTPS-intercepting proxy (e.g. `mitmproxy` configured like Fortinet) to see if we can trigger the same symptom outside the corporate network.
- Patch `undici` to force HTTP/1.1 with `Connection: close` and see if the hang disappears.

Contributions welcome.
