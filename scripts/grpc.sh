#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
case "${1:-check}" in
  check) set -- ;;
  generate) set -- --write ;;
  *) echo "usage: scripts/grpc.sh [check|generate]" >&2; exit 2 ;;
esac
exec python3 "$root/../openhealth-grpc/check.py" --client swift "$@"
