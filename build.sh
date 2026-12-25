#!/bin/sh
# Build the RPM with the Sailfish Platform SDK (Docker image coderus/sailfishos-platform-sdk).
# The package has a small C helper (keepalive), so it is built for the phone's architecture.
set -e
cd "$(dirname "$0")"
TARGET=${TARGET:-SailfishOS-5.2.0.15-aarch64}
rm -rf RPMS
docker run --rm -v "$PWD:/home/nemo/src" coderus/sailfishos-platform-sdk:latest \
  sh -c "cd /home/nemo/src && mb2 --no-fix-version -t $TARGET build" 2>&1 | grep -vE "^WARNING: The requested image"
find RPMS -name '*.rpm'
