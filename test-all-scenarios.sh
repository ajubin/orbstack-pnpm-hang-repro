#!/bin/bash

set -e

TIMEOUT=120  # 2 minutes timeout for each test

echo "# pnpm Install Test Results - $(date)"
echo
echo "Testing various scenarios with timeout of ${TIMEOUT}s each..."
echo

# Clean up function
cleanup() {
    echo "Cleaning up test images..."
    docker rmi -f hang-test-1 hang-test-2 hang-test-3 hang-test-4 2>/dev/null || true
}
trap cleanup EXIT

# Test function
run_test() {
    local name="$1"
    local dockerfile="$2"
    local build_args="$3"
    local image_name="$4"

    echo "## Test: $name"
    echo
    echo "**Command**: \`$build_args docker build -t $image_name -f $dockerfile .\`"
    echo

    start_time=$(date +%s)

    if timeout ${TIMEOUT}s bash -c "$build_args docker build -t $image_name -f $dockerfile . >/dev/null 2>&1"; then
        end_time=$(date +%s)
        duration=$((end_time - start_time))
        echo "**Result**: ✅ **SUCCESS** (${duration}s)"
        echo
    else
        exit_code=$?
        if [ $exit_code -eq 124 ]; then
            echo "**Result**: ❌ **TIMEOUT** (>${TIMEOUT}s) - Likely hanging"
        else
            echo "**Result**: ❌ **FAILED** (exit code: $exit_code)"
        fi
        echo
    fi
}

# Create test Dockerfiles
cat > Dockerfile.test-default <<EOF
FROM node:22-alpine
ENV CI=true
RUN corepack enable
WORKDIR /app
COPY package.json ./
RUN pnpm install
EOF

cat > Dockerfile.test-concurrency-1 <<EOF
FROM node:22-alpine
ENV CI=true
RUN corepack enable
WORKDIR /app
COPY package.json ./
RUN pnpm install --network-concurrency=1
EOF

cat > Dockerfile.test-concurrency-8 <<EOF
FROM node:22-alpine
ENV CI=true
RUN corepack enable
WORKDIR /app
COPY package.json ./
RUN pnpm install --network-concurrency=8
EOF

# Run tests
run_test "Standard Build (Default)" "Dockerfile.test-default" "" "hang-test-1"
run_test "Network Concurrency = 1" "Dockerfile.test-concurrency-1" "" "hang-test-2"
run_test "Network Concurrency = 8" "Dockerfile.test-concurrency-8" "" "hang-test-3"
run_test "Legacy Builder" "Dockerfile.test-default" "DOCKER_BUILDKIT=0 COMPOSE_DOCKER_CLI_BUILD=0" "hang-test-4"

# Test docker run comparison
echo "## Test: Docker Run (Comparison)"
echo
echo "**Command**: \`docker run --rm -e CI=true -v \"\$PWD\":/app -w /app node:22-alpine sh -c 'corepack enable && pnpm install'\`"
echo

start_time=$(date +%s)
if timeout ${TIMEOUT}s docker run --rm -e CI=true -v "$PWD":/app -w /app node:22-alpine sh -c 'corepack enable && pnpm install' >/dev/null 2>&1; then
    end_time=$(date +%s)
    duration=$((end_time - start_time))
    echo "**Result**: ✅ **SUCCESS** (${duration}s)"
else
    exit_code=$?
    if [ $exit_code -eq 124 ]; then
        echo "**Result**: ❌ **TIMEOUT** (>${TIMEOUT}s)"
    else
        echo "**Result**: ❌ **FAILED** (exit code: $exit_code)"
    fi
fi
echo

echo "## Summary"
echo
echo "Test completed. Compare these results with the matrix in TEST_RESULTS.md"
echo
echo "To contribute these results:"
echo "1. Run \`./get-env-info.sh > my-environment.md\`"
echo "2. Combine with these test results"
echo "3. Open an issue or PR with your findings"

# Clean up test Dockerfiles
rm -f Dockerfile.test-*