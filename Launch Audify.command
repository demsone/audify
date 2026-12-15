#!/bin/zsh
set -euo pipefail
PROJECT_ROOT="${0:A:h}"
exec "$PROJECT_ROOT/command.launcher"
