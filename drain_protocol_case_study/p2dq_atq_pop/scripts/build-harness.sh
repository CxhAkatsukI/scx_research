#!/usr/bin/env bash
set -euo pipefail
CASE=/home/cxh/Documents/scx_research-layered-vm/drain_protocol_case_study/p2dq_atq_pop
export CARGO_BUILD_JOBS=${CARGO_BUILD_JOBS:-2}
for variant in probe guard; do
    cd "$CASE/build/scx-$variant"
    export CARGO_TARGET_DIR="$CASE/build/target-$variant-delay"
    cp -n "$CARGO_TARGET_DIR/release/scx_p2dq" "$CARGO_TARGET_DIR/release/scx_p2dq-delay-only"
    cargo build --release -p scx_p2dq > "$CASE/build/$variant-harness-build.log" 2>&1
    sha256sum "$CARGO_TARGET_DIR/release/scx_p2dq" > "$CASE/build/$variant-harness-binary.sha256"
done
