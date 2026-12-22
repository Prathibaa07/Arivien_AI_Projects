#!/usr/bin/env bash
# Compatibility launcher: lets `cd local/vision && ./start.sh` work as in
# docs/local-setup.md and the old setup instructions (vision1.cast missed it).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$HERE/../start-local.sh" "$@"
