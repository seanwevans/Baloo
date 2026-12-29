#!/usr/bin/env bash
set -eu
exec python3 "$(dirname "$0")/compare.py" --runs 11 "$@"
