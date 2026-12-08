#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
exec ssh -F /dev/null -p 22089 \
  -i "$PWD/state/id_ed25519" -o IdentitiesOnly=yes \
  -o UserKnownHostsFile="$PWD/state/known_hosts" \
  -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 \
  -o BatchMode=yes lab@127.0.0.1 "$@"
