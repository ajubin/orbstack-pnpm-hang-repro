# `pnpm install` hangs silently inside `docker build` on OrbStack

Minimal reproducer for a hang observed when running `pnpm install` as a `RUN` step inside a Docker image built with OrbStack. `docker run` of the same commands on the same image works normally. `curl` and `node https.get` of the same URLs work normally. Maven sequential HTTP downloads in the same build work normally.

## TL;DR

Inside `docker build` (both BuildKit and legacy builder), `pnpm install` stops at:

```
Progress: resolved 462, reused 0, downloaded 0, added 0
```

and never progresses. The process is not crashed — it's waiting. No errors. No timeouts. Identical inputs via `docker run` succeed in ~20 seconds.

Evidence points to a bad interaction between **pnpm 10 / undici** and **OrbStack's build-time network sandbox**: one-shot HTTP clients (curl, `https.get`) work fine; clients that reuse connections with keep-alive (npm CLI, pnpm) either hang (pnpm) or timeout-retry repeatedly (npm).

## Environment

- macOS (arm64) with OrbStack
- OrbStack: `orb` binary (version in OrbStack settings)
- Docker: provided by OrbStack
- Node 22-alpine image
- pnpm 10 (via Corepack) — pnpm 6 behaves differently, see below

## Reproduce

```bash
git clone <this-repo>
cd orbstack-pnpm-hang-repro

# Quick test - may or may not hang depending on your environment:
docker build -t hang-repro -f Dockerfile.hang .

# Or run comprehensive tests:
./test-all-scenarios.sh
```

**📊 See [TEST_RESULTS.md](TEST_RESULTS.md) for a complete matrix of tested environments and results.**

Compare with the same commands via `docker run`, which succeeds in ~20s:

```bash
docker run --rm \
  -e CI=true \
  -v "$PWD":/app \
  -w /app \
  node:22-alpine \
  sh -c 'corepack enable && pnpm install'
```

## What we tried that did NOT fix the hang

All still hang at `resolved N, downloaded 0`:

- `--network-concurrency=1` on `pnpm install` (default is 16; GitHub issue [docker/desktop-feedback#260](https://github.com/docker/desktop-feedback/issues/260) reports `--network-concurrency=8` as a workaround — doesn't work here)
- `docker build --network=host`
- Legacy builder (`DOCKER_BUILDKIT=0 COMPOSE_DOCKER_CLI_BUILD=0`) — OrbStack supports both, both hang
- `ENV CI=true`, `ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0`
- `--store-dir=/tmp/pnpm-store --package-import-method=copy` — rules out a filesystem / hardlink / overlay issue (pnpm is stuck *before* any tarball is written)

## What does NOT hang

Same build context, same base image, same registry URL:

- `curl https://registry.npmjs.org/react/-/react-18.3.1.tgz` — completes in ~2s
- `node -e "https.get('https://registry.npmjs.org/react/-/react-18.3.1.tgz', ...)"` — completes in ~2s
- Maven HTTP downloads (sequential HTTP/1.1) — hundreds of POMs, no issue
- `pnpm install` via `docker run` of the same image — ~20s

## What fails differently (not hang)

Inside `docker build`:

- `npm install -g pnpm@6.35.1` takes 71s then fails with `SELF_SIGNED_CERT_IN_CHAIN` on a mirror that is reachable via curl in 0.1s
- With `npm config set strict-ssl false`, pnpm 6 makes requests that return `ERR_INVALID_THIS` (Node 22 × pnpm 6 incompat), and pnpm 6 retries explicitly. **It does not hang** — it fails loudly.

So pnpm 6 (which uses node-fetch) does not exhibit the silent hang. Only pnpm 10 (which uses undici) does.

## Hypothesis

OrbStack's build-time network sandbox drops or mishandles **long-lived HTTP connections with keep-alive** used by `undici`. One-shot HTTP clients (curl, `https.get`) that open a fresh socket per request are unaffected. Clients that reuse connections with an agent pool (`undici`, npm CLI) are blocked.

## Known related issues

- [pnpm/pnpm#7735](https://github.com/pnpm/pnpm/issues/7735) — "Stuck after resolving packages"
- [pnpm/pnpm#8370](https://github.com/pnpm/pnpm/issues/8370) — "pnpm install hangs indefinitely"
- [docker/desktop-feedback#260](https://github.com/docker/desktop-feedback/issues/260) — Docker Sandbox + pnpm network concurrency
- [pnpm/pnpm#4739](https://github.com/pnpm/pnpm/issues/4739) — "pnpm install stuck for ~2 minutes"
- [pnpm discussions#9182](https://github.com/orgs/pnpm/discussions/9182)

## Suggested investigation

- Strace `pnpm install` inside `docker build` to see the syscall at which it blocks (expected: `poll`/`epoll_wait` on a socket that will never see data)
- Verify by forcing `undici` to HTTP/1.1 without keep-alive — no stable env flag exists; patching `undici` would confirm
- Check whether OrbStack's build-time conntrack / NAT has a lower idle timeout than the per-request window used by `undici`'s agent pool

## Environment where the issue does NOT reproduce (April 2026)

**Note**: The hang described above could not be reproduced in the following environment, suggesting the issue may have been resolved in newer versions.

### System Specifications
- **macOS**: 26.3.1 (25D771280a)
- **Hardware**: MacBook Pro (M1 Pro, 32 GB RAM)
- **Host pnpm**: 8.15.4 (via corepack)
- **Host Node**: 24.3.0
- **Host npm**: 10.4.0

### OrbStack & Docker
- **OrbStack**: 2.1.1 (2010100)
- **Docker**: 29.4.0 (API 1.54, BuildKit enabled)
- **Docker Context**: orbstack (active)

### Container Environment
- **Base Image**: node:22-alpine
- **Container pnpm**: 10.33.1 (via corepack)
- **Container Node**: 22.x

### Test Results (All Successful)
- ✅ Standard build: `docker build -t hang-repro -f Dockerfile.hang .` → **2.5s**
- ✅ Docker run: `docker run ... pnpm install` → **2.9s**
- ✅ Network concurrency 1: `--network-concurrency=1` → **19.4s** (slower but works)
- ✅ Legacy builder: `DOCKER_BUILDKIT=0` → **2.8s**
- ✅ Host network: `--network=host` → **3.0s**

### Possible reasons for resolution:
- **OrbStack improvements**: Version 2.1.1 may have fixed networking issues in build context
- **pnpm updates**: Version 10.33.1 may have resolved undici connection handling
- **Docker BuildKit updates**: Newer BuildKit may handle network sandboxing differently

To reproduce the original issue, try with:
- Earlier OrbStack versions (< 2.1.1)
- Earlier pnpm versions (closer to when the issue was first reported)
- More complex dependency trees that stress the connection pool

## Contributing Test Results

Help us map which environments experience the hang:

1. **Capture your environment:**
   ```bash
   ./get-env-info.sh > my-environment.md
   ```

2. **Run all test scenarios:**
   ```bash
   ./test-all-scenarios.sh > my-test-results.md
   ```

3. **Share your results:**
   - Open an issue with both files attached
   - Or create a PR adding your results to `TEST_RESULTS.md`

This helps identify the exact conditions that trigger the problem and track when it gets fixed.
