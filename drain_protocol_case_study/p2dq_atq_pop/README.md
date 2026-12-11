# p2dq ATQ check–pop–use case

## Executive summary

The original runtime experiments used upstream main commit `9344d26331bbdfbeec0e44d3cc444aed54b6a1a0`. This case supports the following claims:

- **Source-level protocol defect:** `consume_llc()` treats an unlocked `scx_atq_nr_queued() > 0` observation as proof that a subsequent `scx_atq_pop()` must succeed, then reads `taskc->pid` without a NULL guard.
- **Formal counterexample:** Verus reports `5 verified, 0 errors` for a fragment-level protocol model, including an unchecked-interleaving witness and safety of the guarded model.
- **Controlled real-BPF reachability:** an instrumented build of the baseline recorded one real `ATQ_NULL_AFTER_NONEMPTY` event. The experiment used bounded timing injection and a small-guest capacity harness; it was not a natural-timing reproduction with an unmodified binary.
- **Consequences remain unverified:** the evidence does not attribute a runnable-task watchdog, guest panic, or stall to the NULL access. Natural-timing runs did not hit the marker, and the guard A/B runs did not produce a comparable event. We therefore do not claim a measured fix or a demonstrated runtime consequence.

A source-only audit on 2026-12-11 found the same defect in upstream main commit `752d510a27ce7e9339c5f3bcbf0b6635ece62055`, now at `main.bpf.c:2733-2739`. ATQ remained disabled by default. The latest commit was not rebuilt or rerun, so the real-BPF evidence below still belongs to the original baseline.

This is **not a drain-bit protocol bug**. It is an **observe–acquire–use ownership protocol** defect. In the counterexample, another consumer successfully acquires the task; the task itself is not lost.

## Source property

In the baseline, `consume_llc()` executes the following ATQ sequence at `main.bpf.c:2711-2717`:

1. Observe `scx_atq_nr_queued(llcx->mig_atq) > 0`.
2. Call `scx_atq_pop(llcx->mig_atq, false)`.
3. Read `taskc->pid` without checking the returned pointer.

The ATQ's internal lock does not cover the caller's earlier observation. After acquiring its own lock, `scx_atq_pop()` checks the queue again and returns `(u64)NULL` if it is empty. Multiple CPUs can consume the same LLC through `dispatch_pick_two()`, so one CPU can remove the final task between another CPU's check and pop.

The minimal counterexample starts with one queued task. Consumers A and B both observe depth one; A pops the task; B pops NULL; B reaches the unchecked use. The model does not claim task loss or assume a particular BPF runtime error.

## Formal evidence

- Model: `model/atq_protocol.rs`
- Verus log: `results/verus-atq-protocol.log`
- Result: `verification results:: 5 verified, 0 errors`

The five proof items cover the unchecked NULL-use witness, acquisition by consumer zero only, safety of the guarded witness, one-step preservation of guarded safety, and the inability of an empty pop to acquire a task. This is a proof about the extracted protocol fragment, not a verification of the complete ATQ implementation or p2dq scheduler.

Reproduce the Verus result with a Verus installation:

```bash
verus --crate-type=lib --crate-name atq_protocol model/atq_protocol.rs
```

An earlier executable exhaustive model is also retained:

```bash
mkdir -p build
rustc --edition=2021 src/model.rs -O -o build/model
./build/model | tee results/model.log
```

It explores 16 interleavings, finding 12 NULL-use outcomes without the guard and zero with it. That executable model is supplementary evidence, not a substitute for the Verus proof.

## Direct real-BPF evidence

`results/nested-probe-controlled-r1/trace.log` contains exactly one target marker:

```text
kworker/1:1-50 [001] d..31 417.943349: bpf_trace_printk: ATQ_NULL_AFTER_NONEMPTY cpu=1 llc=0
```

The record came from a nested QEMU TCG guest running Linux `6.18.8-1-cachyos`. Online and possible CPUs were both `0-1`, with CPU 0 and CPU 1 in LLC 0 and LLC 1 respectively. The run used eight workers, enabled ATQ, disabled PELT, and selected aggressive pick-two parameters. The experimental binary SHA-256 was `9e12b9ce74bd12406ec339fb77b10d2eccd08ff3128434d56f2c4d5fa5775b3f`, matching the build record.

The controlled build applied three patches:

- `src/atq-null-probe.patch`: reports an actual NULL return immediately before the unchecked use;
- `src/atq-delay-10000.patch`: adds 10000 bounded barrier iterations between check and pop, widening but not changing the ownership race;
- `src/atq-capacity-64-harness.patch`: raises the two-CPU guest's ATQ capacity from 2 to 64 to avoid unrelated startup `ENOSPC` failures.

The precise claim is therefore: **in a controlled instrumented build of the baseline, the empty-pop counterexample is reachable in real BPF execution and reaches the immediate predecessor of the unchecked NULL use.** The original status file says `attach_failed` because of a startup watchdog, while the console also records that the scheduler was enabled. The trace hit is valid, but it does not imply a successful full workload window.

## Natural timing and guard controls

| Directory | Conditions | Target markers | Outcome and supported conclusion |
|---|---|---:|---|
| `results/host-probe-natural-r1` | Host with eight single-CPU LLCs; original capacity; no delay; eight workers | 0 | A final `bash[231392] failed to run for 25.102s` watchdog occurred; natural timing is inconclusive and the stall cannot be attributed to NULL |
| `results/nested-probe-controlled-r1` | Two LLCs, capacity 64, 10000 delay iterations | 1 | Direct empty-pop evidence; the 25.085 s watchdog started before the marker, so causality is not established |
| `results/nested-guard-controlled-r1` | Same delay and capacity harness as the probe | 0 | A 26.318 s watchdog occurred; no comparable event, so the repair A/B is inconclusive |
| `results/nested-guard-controlled-r2` | Repeated guard run | 0 | An int3/panic in `sched_balance_update_blocked_averages`; not target NULL evidence |
| `results/nested-probe-controlled-r2` | Added a post-use observation point | 0 | Cancelled after slow guest initialization; no valid runtime data |

`src/atq-null-use-returned.patch` and its build are retained, but the post-use observation run never reached a valid experiment. Consequently, the first probe cannot distinguish among a return after NULL use, a runtime error, and a crash.

## Interference and exclusions

- A two-CPU smoke run with the default capacity of 2 returned `-ENOSPC (-28)` from the enqueue path and called `scx_bpf_error`; this was not the target NULL pop.
- An attempt with `maxcpus=8` but only two online CPUs triggered `non-existent DSQ 0x0`; that topology is excluded from the conclusion.
- Earlier ATQ on/off runs and static CPU loads could all trigger watchdogs. A generic runnable-task watchdog is not direct evidence for this case.
- Zero `atq enq/reenq` counters do not prove unreachability because the ATQ vtime insertion branch does not increment those counters.

See `results/README.md` for per-run records and earlier results. The independent affinity-widening case is in `p2dq_affinity_widen/`; its evidence must not be combined with this ATQ case.

## Artifacts

- Guard and probe patches: `src/atq-null-{guard,probe}.patch`
- Timing and capacity harnesses: `src/atq-delay-10000.patch`, `src/atq-capacity-64-harness.patch`
- Build scripts: `scripts/build-delayed.sh`, `scripts/build-harness.sh`
- Nested experiment runners: `scripts/run-nested-atq-experiment.sh`, `scripts/nested-atq-experiment.sh`
- Build logs: `build/probe-harness-build.log`, `build/guard-harness-build.log`

A miss is always recorded as inconclusive. Raw consoles, traces, scheduler logs, topology, arguments, binary hashes, and exit statuses are retained; generic watchdogs are not presented as direct protocol evidence.
