# Test Results Matrix

## Environment Comparison

| Environment | OrbStack | Docker | pnpm | Node | macOS | Hardware | Status | Duration |
|-------------|----------|--------|------|------|-------|----------|--------|----------|
| **Original Issue** | ? | ? | 10.x | 22-alpine | arm64 | ? | ❌ **HANGS** | ∞ |
| **April 2026 Test** | 2.1.1 | 29.4.0 | 10.33.1 | 22-alpine | 26.3.1 | M1 Pro 32GB | ✅ **WORKS** | 2.5s |

## Detailed Test Results

### Environment: macOS 26.3.1, OrbStack 2.1.1, Docker 29.4.0

#### ✅ **WORKING** Scenarios

| Test Case | Command | Duration | Notes |
|-----------|---------|----------|--------|
| Standard build | `docker build -t hang-repro -f Dockerfile.hang .` | 2.5s | Default pnpm settings |
| Docker run | `docker run ... pnpm install` | 2.9s | Same commands, different context |
| Network concurrency 1 | `pnpm install --network-concurrency=1` | 19.4s | Slower but works |
| Legacy builder | `DOCKER_BUILDKIT=0 docker build ...` | 2.8s | Non-BuildKit build |
| Host network | `docker build --network=host ...` | 3.0s | Bypass network sandbox |

#### ❌ **HANGING** Scenarios

*None observed in this environment*

## Environment Details

### Working Environment (April 2026)
```
System:
  macOS: 26.3.1 (25D771280a)
  Hardware: MacBook Pro M1 Pro, 32 GB RAM

Host Tools:
  Node: 24.3.0
  npm: 10.4.0
  pnpm: 8.15.4 (via corepack)

OrbStack/Docker:
  OrbStack: 2.1.1 (2010100)
  Docker: 29.4.0 (API 1.54)
  Context: orbstack

Container:
  Image: node:22-alpine
  pnpm: 10.33.1 (downloaded via corepack)
```

### Original Problem Environment
```
System:
  macOS: ? (arm64)
  Hardware: ?

OrbStack/Docker:
  OrbStack: ? (< 2.1.1)
  Docker: ?

Container:
  Image: node:22-alpine
  pnpm: 10.x (exact version unknown)
```

## How to Test Your Environment

1. **Get your environment info:**
   ```bash
   ./get-env-info.sh
   ```

2. **Run the test suite:**
   ```bash
   ./test-all-scenarios.sh
   ```

3. **Report results:**
   Add your results to this table by creating a PR or issue.

## Contributing Test Results

If you experience the hang or have different results:

1. Run `./get-env-info.sh` to capture your environment
2. Run `./test-all-scenarios.sh` to test all scenarios
3. Open an issue with:
   - Your environment output
   - Which scenarios hang vs work
   - Timing information

This will help identify the exact conditions that cause the problem.