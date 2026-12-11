# Runtime results index

## Current conclusion: controlled direct hit; natural reproduction and consequences unverified

The runtime experiments correspond to upstream main `9344d26331bbdfbeec0e44d3cc444aed54b6a1a0` on CachyOS Linux `6.18.8-1-cachyos`. The Verus result is in `verus-atq-protocol.log`: five verified items and zero errors. See the parent `README.md` for the model and evidence boundaries. A source-only audit on 2026-12-11 confirmed that the defect remained in upstream main `752d510a27ce7e9339c5f3bcbf0b6635ece62055`; that newer commit was not rerun.

| Directory | Timing / environment | NULL markers | Assessment |
|---|---|---:|---|
| `host-probe-natural-r1` | Host with eight single-CPU LLCs, original capacity, no delay, eight workers | 0 | Inconclusive; the final watchdog was `bash[231392] failed to run for 25.102s` and cannot be attributed to ATQ NULL |
| `nested-probe-controlled-r1` | Two LLCs, 10000 check–pop delay iterations, capacity 64 harness | 1 | **Direct empty-pop hit**; `trace.log` records `ATQ_NULL_AFTER_NONEMPTY cpu=1 llc=0` at 417.943349 |
| `nested-guard-controlled-r1` | Same delay and capacity as the controlled probe | 0 | Inconclusive; 26.318 s watchdog, without a comparable event for a repair A/B |
| `nested-guard-controlled-r2` | Repeated guard run | 0 | Inconclusive; `sched_balance_update_blocked_averages` int3/panic, not target evidence |
| `nested-probe-controlled-r2` | Post-use observation version | 0 | Cancelled after slow initialization; startup console only, not a valid experiment |
| `nested-probe-smoke-r2` | Two CPUs with default ATQ capacity 2 | 0 | `scx_atq_insert` returned `-28`; capacity interference |
| `nested-probe-natural-r1` | Topology attempt with two online and eight possible CPUs | 0 | `non-existent DSQ 0x0`; excluded configuration |

The controlled probe binary SHA-256 is `9e12b9ce74bd12406ec339fb77b10d2eccd08ff3128434d56f2c4d5fa5775b3f`. Its `binary.sha256` and `build/probe-harness-binary.sha256` match. The console records scheduler enabled at 394.941406 and watchdog disabled at 419.992589; the target trace is at 417.943349. The watchdog's 25-second interval therefore started before the NULL marker, so the marker cannot be blamed for that stall.

The controlled probe used `atq-null-probe.patch`, `atq-delay-10000.patch`, and `atq-capacity-64-harness.patch`. The conclusion is limited to controlled real-BPF reachability on the baseline. It is neither a natural reproduction with an unmodified binary nor evidence of what happens after the NULL use. Neither guard run produced the target marker, so a successful runtime repair A/B is not claimed.

After the experiments, the host's `/sys/kernel/sched_ext/state` was `disabled`, and nested QEMU processes were removed. The outer VirtualBox VM was not rebooted or paused.

## Earlier results: reproducible watchdogs, but not ATQ-specific

These runs used CachyOS Linux `6.18.8-1-cachyos` on a KVM host with eight single-CPU LLCs. With the same binary and 96-worker load, both ATQ-on and ATQ-off groups triggered watchdogs. These logs therefore **do not support a causal ATQ NULL-pop claim**.

| Directory | ATQ | Parameters / load | Watchdog | Scheduler exit |
|---|---|---|---:|---:|
| `atq-saturated` | on | Aggressive tuning plus stress-ng | 25.118 s | 1 (the first script did not record an exit-code field) |
| `atq-on-aggressive-r2` | on | Same | 25.295 s | 1 |
| `atq-off-aggressive-r1` | off | Same | 33.048 s | 1 |
| `atq-off-aggressive-r2` | off | Same | 25.001 s | 1 |
| `atq-on-default-r1` | on | Default parameters plus stress-ng | 25.554 s | 1 |
| `atq-off-default-r1` | off | Default parameters plus stress-ng | 35.829 s | 1 |
| `spin96-off-default-r1` | off | Default parameters plus 96 static CPU-only workers | 34.008 s | 1 |
| `spin96-off-default-r2` | off | Same | 35.997 s | 1 |

Normal baselines completed successfully: stress-ng without sched_ext ran for about 60 seconds with all 96 stressors passing, and the static CPU-only program without sched_ext also completed 60 seconds and reaped all 96 workers. The load alone therefore did not necessarily cause the failures.

In `atq-saturated/scheduler.log`, lines 90–98 record `kworker/u39:4[13361] failed to run for 25.118s`, and line 220 records the corresponding `Error: EXIT`. In the debug dump, that task has `dsq_id=(n/a)`, `ops_state/qseq=2`, and `SCX_EV_BYPASS_ACTIVATE: 1`.

Zero `atq enq/reenq` counters do not establish that ATQ was unused: the `P2DQ_ENQUEUE_PROMISE_ATQ_VTIME` insertion path does not increment `P2DQ_STAT_ATQ_ENQ`. These earlier runs contain no NULL record, and the ATQ-off controls failed in the same way. They are retained only as interference-exclusion evidence and must not be conflated with the later controlled direct hit.

The stronger, independent affinity-widening case is in `p2dq_affinity_widen/`. Generic stall logs from that directory must not be used as ATQ reproduction evidence.

`atq-saturated-invalid-args/` contains only an argument-validation failure and is not counted as an experiment.

## Executable model

`model.log` reports 16 explored interleavings for the extracted source fragment: 12 NULL dereferences without a guard and zero with the guard. This executable model is neither a complete scheduler proof nor a runtime result; the separate Verus log contains the formal fragment-level proof.
