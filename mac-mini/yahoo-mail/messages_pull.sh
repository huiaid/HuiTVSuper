#!/bin/bash
# wrapper; attributedBody decode added 2026-10-18; old version in messages_pull.sh.bak-20261018
exec python3 "$(dirname "$0")/messages_pull.py" "$@"
