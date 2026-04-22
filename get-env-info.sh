#!/bin/bash

echo "# Environment Information - $(date)"
echo

echo "## System"
echo "- **OS**: $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
echo "- **Hardware**: $(system_profiler SPHardwareDataType | grep 'Model Name:' | cut -d: -f2 | xargs)"
echo "- **Chip**: $(system_profiler SPHardwareDataType | grep 'Chip:' | cut -d: -f2 | xargs)"
echo "- **Memory**: $(system_profiler SPHardwareDataType | grep 'Memory:' | cut -d: -f2 | xargs)"
echo

echo "## Host Tools"
echo "- **Node**: $(node --version)"
echo "- **npm**: $(npm --version)"
echo "- **pnpm**: $(corepack pnpm --version) (via corepack)"
echo

echo "## OrbStack/Docker"
echo "- **OrbStack**: $(orb version | head -1)"
echo "- **Docker**: $(docker version --format 'Client {{.Client.Version}}, Server {{.Server.Version}}')"
echo "- **Context**: $(docker context show)"
echo "- **BuildKit**: $(docker buildx version | head -1 | cut -d' ' -f2)"
echo

echo "## Container Info (from node:22-alpine)"
echo "- **Base Image**: node:22-alpine"
docker run --rm node:22-alpine sh -c '
echo "- **Node in container**: $(node --version)"
echo "- **npm in container**: $(npm --version)"
echo "- **pnpm via corepack**: $(corepack enable > /dev/null 2>&1 && corepack pnpm --version)"
'
echo

echo "## Network Test"
echo "Testing basic connectivity..."
if curl -s --max-time 5 https://registry.npmjs.org/react > /dev/null; then
    echo "- **npmjs.org connectivity**: ✅ OK"
else
    echo "- **npmjs.org connectivity**: ❌ FAILED"
fi