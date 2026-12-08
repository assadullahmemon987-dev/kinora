#!/usr/bin/env bash
# Makes kinora-server.tar.gz: server code, deploy files and the built web app.
set -euo pipefail
cd "$(dirname "$0")/.."
(cd app && flutter build web --release)
rm -rf deploy/web && cp -r app/build/web deploy/web
tar czf kinora-server.tar.gz --transform 's,^,kinora/,' --exclude node_modules server deploy .dockerignore
echo "Created kinora-server.tar.gz"
