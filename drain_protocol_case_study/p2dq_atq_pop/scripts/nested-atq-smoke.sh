#!/usr/bin/env bash
set -uo pipefail
CASE=/home/cxh/Documents/scx_research-layered-vm/drain_protocol_case_study/p2dq_atq_pop
BIN=${BIN:-$CASE/build/target-probe/release/scx_p2dq}
OUT=${OUT:-$CASE/results/nested-probe-smoke}
mkdir -p "$OUT"
{
    date -Is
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
printf '%s\n' --atq-enabled true --enable-pelt false --hw-auto-optimize false --stats 1 > "$OUT/scheduler.args"
"$BIN" --atq-enabled true --enable-pelt false --hw-auto-optimize false --stats 1 \
    > "$OUT/scheduler.log" 2>&1 &
pid=$!
cleanup() {
    set +e
    kill -INT "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
}
trap cleanup EXIT INT TERM
attached=0
for _ in $(seq 1 80); do
    if [[ $(cat /sys/kernel/sched_ext/state) == enabled ]]; then
        attached=1
        break
    fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.25
done
if (( ! attached )); then
    wait "$pid"
    status=$?
    printf '{"attached":false,"scheduler_exit":%d}\n' "$status" > "$OUT/status.json"
    cat "$OUT/status.json"
    exit 1
fi
sleep 2
kill -INT "$pid"
wait "$pid"
status=$?
pid=
printf '{"attached":true,"scheduler_exit":%d,"sched_ext":"%s"}\n' \
    "$status" "$(cat /sys/kernel/sched_ext/state)" > "$OUT/status.json"
cat "$OUT/topology.txt"
cat "$OUT/status.json"
