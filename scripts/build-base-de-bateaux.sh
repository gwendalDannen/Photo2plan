#!/bin/bash
# Ancienne commande conservée : elle construit désormais Le Port.app.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec "$SCRIPT_DIR/build-le-port.sh" "$@"
