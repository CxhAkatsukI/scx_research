#!/usr/bin/env bash
set -uo pipefail
CASE=/home/cxh/Documents/scx_research-layered-vm/drain_protocol_case_study/p2dq_atq_pop
ROOT=$CASE/../p2dq_affinity_widen/build/nested-root
PYVER=$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')
export PATH=$ROOT/usr/bin:$PATH
export PYTHONPATH=$ROOT/usr/lib/python$PYVER/site-packages
export LD_LIBRARY_PATH=$ROOT/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
BIN=${BIN:-$CASE/build/target-probe/release/scx_p2dq}
OUT=${OUT:-$CASE/results/nested-probe-natural-r1}
LOAD_BIN=${LOAD_BIN:-$CASE/build/spinload}
RUN_SECS=${RUN_SECS:-30}
WORKERS=${WORKERS:-16}
TIMING_INJECTION=${TIMING_INJECTION:-false}
mkdir -p "$OUT"
timeout 1800 vng --run /boot/vmlinuz-linux-cachyos \
    --disable-kvm --force-9p --force-initramfs --verbose \
    --cpus 2 --memory 1G \
    --qemu-opts='-smp 2,sockets=2,cores=1,threads=1' \
    --rwdir="$OUT" \
    --append 'noapic' \
    --exec "BIN=$BIN OUT=$OUT LOAD_BIN=$LOAD_BIN RUN_SECS=$RUN_SECS WORKERS=$WORKERS TIMING_INJECTION=$TIMING_INJECTION bash $CASE/scripts/nested-atq-experiment.sh" \
    > "$OUT/console.log" 2>&1
status=$?
printf 'vng_exit=%d\n' "$status" > "$OUT/vng-status.txt"
exit "$status"
