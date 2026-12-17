#!/usr/bin/env bash
set -euo pipefail
here=$(cd -P -- "$(dirname -- "$0")" && pwd)
exec bash "$here/../../../core/linear/scripts/${0##*/}" "$@"
