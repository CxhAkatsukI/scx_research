#!/usr/bin/env bash
set -uo pipefail
CASE=/home/cxh/Documents/scx_research-layered-vm/drain_protocol_case_study/p2dq_atq_pop
BIN=${BIN:-$CASE/build/target-probe/release/scx_p2dq}
OUT=${OUT:-$CASE/results/nested-probe-natural-r1}
LOAD_BIN=${LOAD_BIN:-$CASE/build/spinload}
RUN_SECS=${RUN_SECS:-30}
WORKERS=${WORKERS:-16}
TIMING_INJECTION=${TIMING_INJECTION:-false}
START=$(date -Is)
SCHED_PID=
LOAD_PID=
TRACE_PID=
mkdir -p "$OUT"

cleanup() {
    set +e
    if [[ -n $LOAD_PID ]]; then
        kill -TERM "$LOAD_PID" 2>/dev/null
        wait "$LOAD_PID" 2>/dev/null
    fi
    if [[ -n $SCHED_PID ]]; then
        kill -INT "$SCHED_PID" 2>/dev/null
        wait "$SCHED_PID" 2>/dev/null
    fi
    if [[ -n $TRACE_PID ]]; then
        kill -TERM "$TRACE_PID" 2>/dev/null
        wait "$TRACE_PID" 2>/dev/null
    fi
}
trap cleanup EXIT INT TERM

{
    printf 'start=%s\n' "$START"
    uname -a
    printf 'online=%s possible=%s present=%s\n' \
        "$(cat /sys/devices/system/cpu/online)" \
        "$(cat /sys/devices/system/cpu/possible)" \
        "$(cat /sys/devices/system/cpu/present)"
    lscpu -e=CPU,CORE,SOCKET,NODE,CACHE,ONLINE
    for cpu in /sys/devices/system/cpu/cpu[0-9]*; do
        printf '%s package=%s core=%s llc=%s\n' "$cpu" \
            "$(cat "$cpu/topology/physical_package_id")" \
            "$(cat "$cpu/topology/core_id")" \
            "$(cat "$cpu/cache/index3/shared_cpu_list")"
    done
} > "$OUT/topology.txt"
sha256sum "$BIN" > "$OUT/binary.sha256"
sha256sum "$LOAD_BIN" > "$OUT/load.sha256"
printf '{"start":"%s","kernel":"%s","run_secs":%d,"workers":%d,"timing_injection":%s}\n' \
    "$START" "$(uname -r)" "$RUN_SECS" "$WORKERS" "$TIMING_INJECTION" > "$OUT/config.json"
ARGS=(
    --atq-enabled true
    --enable-pelt false
    --hw-auto-optimize false
    --wakeup-llc-migrations
    --dispatch-lb-busy 99
    --saturated-percent 100
    --min-llc-runs-pick2 0
    --lb-slack-factor 0
    --stats 1
)
printf '%s\n' "${ARGS[@]}" > "$OUT/scheduler.args"
printf '%s %s %s\n' "$LOAD_BIN" "$WORKERS" "$RUN_SECS" > "$OUT/load.args"

cat /sys/kernel/tracing/trace_pipe > "$OUT/trace.log" &
TRACE_PID=$!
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
    wait "$SCHED_PID"
    sched_status=$?
    SCHED_PID=
    if [[ -n $TRACE_PID ]]; then
        kill -TERM "$TRACE_PID" 2>/dev/null || true
        wait "$TRACE_PID" 2>/dev/null || true
        TRACE_PID=
    fi
    null_after_nonempty=$(grep -c 'ATQ_NULL_AFTER_NONEMPTY' "$OUT/trace.log" 2>/dev/null || true)
    null_guard=$(grep -c 'ATQ_NULL_GUARD' "$OUT/trace.log" 2>/dev/null || true)
    null_total=$((null_after_nonempty + null_guard))
    result=attach_failed
    (( null_total > 0 )) && result=direct_null_pop_observed_before_attach
    printf '{"attached":false,"scheduler_exit":%d,"null_after_nonempty":%d,"null_guard":%d,"result":"%s"}\n' \
        "$sched_status" "$null_after_nonempty" "$null_guard" "$result" > "$OUT/status.json"
    dmesg --since "$START" > "$OUT/kernel.log" 2>/dev/null || true
    cat "$OUT/status.json"
    exit 1
fi

"$LOAD_BIN" "$WORKERS" "$RUN_SECS" > "$OUT/load.log" 2>&1 &
LOAD_PID=$!
for _ in $(seq 1 "$RUN_SECS"); do
    sleep 1
    kill -0 "$SCHED_PID" 2>/dev/null || break
    kill -0 "$LOAD_PID" 2>/dev/null || break
done

scheduler_alive=0
kill -0 "$SCHED_PID" 2>/dev/null && scheduler_alive=1
if (( scheduler_alive )); then
    kill -INT "$SCHED_PID" 2>/dev/null || true
fi
wait "$SCHED_PID"
scheduler_exit=$?
SCHED_PID=

load_alive=0
kill -0 "$LOAD_PID" 2>/dev/null && load_alive=1
if (( load_alive )); then
    kill -TERM "$LOAD_PID" 2>/dev/null || true
fi
wait "$LOAD_PID"
load_exit=$?
LOAD_PID=

# Stop tracing only after scheduler shutdown, then count a quiescent file.
if [[ -n $TRACE_PID ]]; then
    kill -TERM "$TRACE_PID" 2>/dev/null || true
    wait "$TRACE_PID" 2>/dev/null || true
    TRACE_PID=
fi
null_after_nonempty=$(grep -c 'ATQ_NULL_AFTER_NONEMPTY' "$OUT/trace.log" 2>/dev/null || true)
null_guard=$(grep -c 'ATQ_NULL_GUARD' "$OUT/trace.log" 2>/dev/null || true)
null_total=$((null_after_nonempty + null_guard))
result=inconclusive
(( null_total > 0 )) && result=direct_null_pop_observed
sched_ext_state=$(cat /sys/kernel/sched_ext/state 2>/dev/null || echo unavailable)
printf '{"attached":true,"scheduler_alive_after_window":%d,"scheduler_exit":%d,"load_alive_after_window":%d,"load_exit":%d,"sched_ext_state":"%s","null_after_nonempty":%d,"null_guard":%d,"result":"%s"}\n' \
    "$scheduler_alive" "$scheduler_exit" "$load_alive" "$load_exit" "$sched_ext_state" \
    "$null_after_nonempty" "$null_guard" "$result" > "$OUT/status.json"
dmesg --since "$START" > "$OUT/kernel.log" 2>/dev/null || true
cat "$OUT/status.json"
