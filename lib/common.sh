#!/usr/bin/env bash
# Shared helpers, sourced by the scripts in bin/.

LOG_FILE="${LOG_FILE:-}"

have() { command -v "$1" >/dev/null 2>&1; }

# log LEVEL MESSAGE: timestamped line to stdout, appended to LOG_FILE when writable.
log() {
    local level="$1" line
    shift
    line="$(date '+%Y-%m-%dT%H:%M:%S%z') [$level] $*"
    printf '%s\n' "$line"
    if [[ -n "$LOG_FILE" ]]; then
        { printf '%s\n' "$line" >>"$LOG_FILE"; } 2>/dev/null || true
    fi
}

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 3
}

# Best-effort masking of common secrets. Reads stdin, writes stdout.
redact() {
    sed -E \
        -e 's/((password|passwd|secret|token|api[_-]?key)[A-Za-z0-9_-]*["'\'']?[[:space:]]*[=:][[:space:]]*["'\'']?)[^[:space:]"'\'',;&]+/\1[REDACTED]/Ig' \
        -e 's/(authorization:[[:space:]]*(bearer|basic)[[:space:]]+)[^[:space:]]+/\1[REDACTED]/Ig' \
        -e 's#(://[^/:@[:space:]]+:)[^@/[:space:]]+@#\1[REDACTED]@#g' \
        -e 's/AKIA[0-9A-Z]{16}/[REDACTED]/g'
}
