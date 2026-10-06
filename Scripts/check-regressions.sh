#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/RegressionModuleCache
sources=(DynoIsland/**/*.swift)
sources=(${sources:#DynoIsland/App/DynoIslandApp.swift})
sources=(${sources:#DynoIsland/App/AppDelegate.swift})
xcrun swiftc -parse-as-library -swift-version 5 -D DEBUG \
  -module-cache-path build/RegressionModuleCache \
  "${sources[@]}" Tests/RegressionChecks.swift -o build/RegressionChecks
testDirectory="$(mktemp -d /tmp/dyno-regression.XXXXXX)"
DYNO_DATA_DIRECTORY="$testDirectory" build/RegressionChecks
