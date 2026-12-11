#!/usr/bin/env bash
set -euo pipefail
CASE=/home/cxh/Documents/scx_research-layered-vm/drain_protocol_case_study/p2dq_atq_pop
export CARGO_BUILD_JOBS=${CARGO_BUILD_JOBS:-2}
export CARGO_TARGET_DIR=$CASE/build/target-probe-delay
cd "$CASE/build/scx-probe"
cp -n "$CARGO_TARGET_DIR/release/scx_p2dq" "$CARGO_TARGET_DIR/release/scx_p2dq-harness-pre-use"
cargo build --release -p scx_p2dq > "$CASE/build/probe-post-use-build.log" 2>&1
sha256sum "$CARGO_TARGET_DIR/release/scx_p2dq" > "$CASE/build/probe-post-use-binary.sha256"
