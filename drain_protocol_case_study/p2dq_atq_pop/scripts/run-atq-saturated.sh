#!/usr/bin/env bash
set -uo pipefail

CASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCX_ROOT="${SCX_ROOT:-$CASE_DIR/../layered/.vm-run/scx-v1.1.4}"
BIN="${P2DQ_BIN:-$SCX_ROOT/target/release/scx_p2dq}"
RUN_SECS="${RUN_SECS:-60}"
WORKERS="${WORKERS:-96}"
ATQ_ENABLED="${ATQ_ENABLED:-true}"
AGGRESSIVE="${AGGRESSIVE:-true}"
LOAD_BIN="${LOAD_BIN:-}"
OUT="${OUT:-$CASE_DIR/results/atq-saturated}"
START="$(date -Is)"
SCHED_PID=""
LOAD_PID=""

cleanup() {
    set +e
    [[ -n "$LOAD_PID" ]] && kill -TERM "$LOAD_PID" 2>/dev/null
    [[ -n "$LOAD_PID" ]] && wait "$LOAD_PID" 2>/dev/null
    [[ -n "$SCHED_PID" ]] && kill -INT "$SCHED_PID" 2>/dev/null
    [[ -n "$SCHED_PID" ]] && wait "$SCHED_PID" 2>/dev/null
}
trap cleanup EXIT INT TERM

[[ $EUID -eq 0 ]] || { echo "run as root" >&2; exit 2; }
[[ -x $BIN ]] || { echo "missing scheduler: $BIN" >&2; exit 2; }
[[ $ATQ_ENABLED == true || $ATQ_ENABLED == false ]] || {
    echo "ATQ_ENABLED must be true or false" >&2; exit 2;
}
[[ $AGGRESSIVE == true || $AGGRESSIVE == false ]] || {
    echo "AGGRESSIVE must be true or false" >&2; exit 2;
}
[[ $(cat /sys/kernel/sched_ext/state 2>/dev/null) == disabled ]] || {
    echo "sched_ext must be disabled" >&2; exit 2;
}
if [[ -n $LOAD_BIN ]]; then
    [[ -x $LOAD_BIN ]] || { echo "missing load generator: $LOAD_BIN" >&2; exit 2; }
    LOAD=("$LOAD_BIN" "$WORKERS" "$RUN_SECS")
else
    command -v stress-ng >/dev/null || { echo "stress-ng is required" >&2; exit 2; }
    LOAD=(stress-ng --cpu "$WORKERS" --cpu-method matrixprod --timeout "${RUN_SECS}s")
fi
mkdir -p "$OUT"
sha256sum "$BIN" > "$OUT/binary.sha256"
printf '{"start":"%s","kernel":"%s","run_secs":%d,"workers":%d,"atq_enabled":%s,"aggressive":%s,"load_bin":"%s"}\n' \
    "$START" "$(uname -r)" "$RUN_SECS" "$WORKERS" "$ATQ_ENABLED" "$AGGRESSIVE" "$LOAD_BIN" > "$OUT/config.json"

ARGS=(--atq-enabled "$ATQ_ENABLED" --stats 1)
if [[ $AGGRESSIVE == true ]]; then
    ARGS+=(
        --hw-auto-optimize false
        --wakeup-llc-migrations
        --dispatch-lb-busy 99
        --saturated-percent 100
        --min-llc-runs-pick2 0
        --lb-slack-factor 0
    )
fi
printf '%s\n' "${ARGS[@]}" > "$OUT/scheduler.args"
printf '%s\n' "${LOAD[@]}" > "$OUT/load.args"
"$BIN" "${ARGS[@]}" > "$OUT/scheduler.log" 2>&1 &
SCHED_PID=$!

attached=0
for _ in $(seq 1 120); do
    if [[ $(cat /sys/kernel/sched_ext/state 2>/dev/null) == enabled ]]; then
        attached=1
        break
    fi
    kill -0 "$SCHED_PID" 2>/dev/null || break
    sleep 0.25
done
if (( ! attached )); then
    wait "$SCHED_PID"; status=$?
    printf '{"attached":false,"scheduler_exit":%d,"result":"attach_failed"}\n' "$status" > "$OUT/status.json"
    dmesg --since "$START" > "$OUT/kernel.log" 2>/dev/null || true
    SCHED_PID=""
    cat "$OUT/status.json"
    exit 1
fi

"${LOAD[@]}" > "$OUT/load.log" 2>&1 &
LOAD_PID=$!
for _ in $(seq 1 "$RUN_SECS"); do
    sleep 1
    if ! kill -0 "$SCHED_PID" 2>/dev/null; then
        break
    fi
    kill -0 "$LOAD_PID" 2>/dev/null || break
done

scheduler_alive=0
kill -0 "$SCHED_PID" 2>/dev/null && scheduler_alive=1
scheduler_exit=null
if (( ! scheduler_alive )); then
    wait "$SCHED_PID"; scheduler_exit=$?
    SCHED_PID=""
fi
load_alive=0
kill -0 "$LOAD_PID" 2>/dev/null && load_alive=1
printf '{"attached":true,"scheduler_alive_after_window":%d,"scheduler_exit":%s,"load_alive_after_window":%d,"sched_ext_state":"%s","result":"%s"}\n' \
    "$scheduler_alive" "$scheduler_exit" "$load_alive" "$(cat /sys/kernel/sched_ext/state 2>/dev/null)" \
    "$([[ $scheduler_alive -eq 1 ]] && echo inconclusive || echo scheduler_exited)" > "$OUT/status.json"
dmesg --since "$START" > "$OUT/kernel.log" 2>/dev/null || true
cat "$OUT/status.json"
