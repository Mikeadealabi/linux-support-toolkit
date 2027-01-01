#!/usr/bin/env bash
# Tests for both scripts. systemctl, curl, df and sleep are stubbed, so no root or systemd is needed.
# shellcheck disable=SC2016  # stub bodies are meant to expand later
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export FAKE="$TMP/fake"
mkdir -p "$TMP/bin" "$FAKE"
PASS=0 FAIL=0

stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$TMP/bin/$1"; chmod +x "$TMP/bin/$1"; }
stub systemctl '
case "$1" in
  is-active) cat "$FAKE/state" ;;
  show) cat "$FAKE/load" ;;
  restart) [[ -f "$FAKE/restart_works" ]] && echo active >"$FAKE/state" ;;
esac
exit 0'
stub curl '[[ ! -f "$FAKE/http_down" ]]'
stub df 'printf "h\nfs 100 1 1 %s%% /\n" "$(cat "$FAKE/disk")"'
stub sleep 'exit 0'

printf 'MemTotal: 1000 kB\nMemAvailable: 900 kB\n' >"$TMP/meminfo"

reset() {
    rm -rf "${FAKE:?}"/* "$TMP/state"
    echo active >"$FAKE/state"
    echo loaded >"$FAKE/load"
    echo 10 >"$FAKE/disk"
    cat >"$TMP/monitor.conf" <<EOF
SERVICES=(web)
STATE_DIR="$TMP/state"
MAX_RESTARTS=2
EOF
}

run() {
    OUT="$(PATH="$TMP/bin:$PATH" MEMINFO="$TMP/meminfo" \
        bash "$ROOT/bin/monitor-services.sh" -c "$TMP/monitor.conf" "$@" 2>&1)"
    RC=$?
}

expect() { # expect NAME EXIT_CODE TEXT
    if [[ $RC -eq $2 && "$OUT" == *"$3"* ]]; then
        PASS=$((PASS + 1)); echo "ok   $1"
    else
        FAIL=$((FAIL + 1)); echo "FAIL $1 (exit $RC, wanted $2 and '$3')"
        echo "$OUT"
    fi
}

reset; run
expect "healthy host exits 0" 0 "overall status: OK"

reset; echo failed >"$FAKE/state"; run
expect "failed service is critical" 2 "state is failed"

reset; echo not-found >"$FAKE/load"; run
expect "unknown service is critical" 2 "not installed"

reset; echo failed >"$FAKE/state"; touch "$FAKE/restart_works"; run -r
expect "restart recovers the service" 1 "recovered after restart"

reset; echo failed >"$FAKE/state"; run -r; run -r; run -r
expect "restart limit stops the loop" 2 "Restart limit reached"

reset; echo 'HTTP_CHECKS=("web|http://x")' >>"$TMP/monitor.conf"; touch "$FAKE/http_down"; run
expect "active but not answering is caught" 2 "active but not answering"

reset; echo failed >"$FAKE/state"; mkdir -p "$TMP/state"; touch "$TMP/state/web.maintenance"; run -r
expect "maintenance mode skips restart" 1 "In maintenance"

reset; echo 85 >"$FAKE/disk"; run
expect "disk warning threshold" 1 "disk usage on / is 85%"

reset; echo 95 >"$FAKE/disk"; run
expect "disk critical threshold" 2 "overall status: CRITICAL"

reset; rm "$TMP/monitor.conf"; run
expect "missing config is unknown" 3 "cannot read config"

# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
OUT="$(printf '%s\n' 'DB_PASSWORD=hunter2' 'Authorization: Bearer abc.def' \
    'postgres://app:s3cret@db/x' '{"api_key": "zzz999"}' 'Failed password for root' | redact)"
RC=0
if [[ "$OUT" == *hunter2* || "$OUT" == *abc.def* || "$OUT" == *s3cret* || "$OUT" == *zzz999* ]]; then RC=1; fi
expect "secrets are redacted, normal log lines kept" 0 "Failed password for root"

OUT="$(bash "$ROOT/bin/collect-logs.sh" -o "$TMP/out" -u cron 2>&1)"
RC=$?
expect "collector finishes" 0 "bundle ready"
OUT="$(tar -tzf "$TMP"/out/support-*.tar.gz 2>&1)"
RC=$?
expect "bundle contains a summary" 0 "summary.txt"

echo
echo "$PASS passed, $FAIL failed"
((FAIL == 0))
