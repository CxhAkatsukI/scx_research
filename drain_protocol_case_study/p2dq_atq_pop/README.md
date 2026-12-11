# p2dq ATQ check–pop–use case

## Executive summary

p2dq can read through a NULL pointer when two CPUs consume tasks from the same ATQ. A CPU observes a nonempty queue, another CPU removes the last task, and the first CPU receives NULL from `scx_atq_pop()`. The next source expression reads `taskc->pid` without checking the pointer.

The runtime experiments used upstream main commit `9344d26331bbdfbeec0e44d3cc444aed54b6a1a0`. A source audit on 2026-12-11 found the same code in commit `752d510a27ce7e9339c5f3bcbf0b6635ece62055`, at `main.bpf.c:2733-2739`. ATQ is disabled by default; reaching this branch requires `atq_enabled=true`.

Verus verifies the extracted protocol with **5 verified items and 0 errors**. A controlled real-BPF experiment then captured an actual NULL return after a nonempty observation. That run used a bounded delay to widen the race window and a capacity harness for the two-CPU guest. The natural-timing run recorded zero markers, and the experiments did not record what happened after the invalid read.

## Source property

The baseline executes this sequence at `main.bpf.c:2711-2717`:

1. Read `scx_atq_nr_queued(llcx->mig_atq) > 0`.
2. Call `scx_atq_pop(llcx->mig_atq, false)`.
3. Read `taskc->pid` from the returned pointer.

The depth observation occurs outside the ATQ lock. `scx_atq_pop()` later acquires the lock, checks the queue again, and returns `(u64)NULL` when another consumer has emptied it. `dispatch_pick_two()` allows several CPUs to select the same LLC, so they can race for its final task.

With one queued task, consumers A and B can both read depth one. A acquires the task, B receives NULL, and B evaluates `taskc->pid` with `taskc=NULL`. The task belongs to A throughout this interleaving.

## Formal evidence

The protocol model is in `model/atq_protocol.rs`; the verifier output is in `results/verus-atq-protocol.log`:

```text
verification results:: 5 verified, 0 errors
```

The proofs construct the unchecked NULL-use interleaving and verify four related properties: consumer zero acquires the task, the guarded witness avoids NULL use, every guarded step preserves this safety property, and an empty pop acquires no task. The model covers observation, acquisition, and use by two consumers.

Run the proof with Verus:

```bash
verus --crate-type=lib --crate-name atq_protocol model/atq_protocol.rs
```

The executable model in `src/model.rs` exhaustively explores the same two-consumer protocol:

```bash
mkdir -p build
rustc --edition=2021 src/model.rs -O -o build/model
./build/model | tee results/model.log
```

Its 16 interleavings contain 12 NULL-use outcomes in the source version. Adding the guard removes all 12 outcomes.

## Direct real-BPF evidence

The controlled run recorded exactly one target event in `results/nested-probe-controlled-r1/trace.log`:

```text
kworker/1:1-50 [001] d..31 417.943349: bpf_trace_printk: ATQ_NULL_AFTER_NONEMPTY cpu=1 llc=0
```

The probe emits this message after `scx_atq_pop()` returns NULL and before the source reads `taskc->pid`. The event establishes execution of the race on a real BPF scheduler.

The nested QEMU TCG guest ran Linux `6.18.8-1-cachyos` with two online and possible CPUs. CPU 0 belonged to LLC 0, and CPU 1 belonged to LLC 1. The workload had eight workers; ATQ and aggressive pick-two balancing were enabled, while PELT was disabled. The binary SHA-256 was `9e12b9ce74bd12406ec339fb77b10d2eccd08ff3128434d56f2c4d5fa5775b3f`, matching `build/probe-harness-binary.sha256`.

Three patches produced the experimental build:

- `src/atq-null-probe.patch` logs a NULL return immediately before the unchecked use.
- `src/atq-delay-10000.patch` executes 10000 bounded barrier iterations between the depth check and pop.
- `src/atq-capacity-64-harness.patch` sets the small guest's ATQ capacity to 64, avoiding the startup `ENOSPC` failure caused by capacity 2.

The console records the scheduler as enabled at 394.941406. A watchdog disabled it at 419.992589. The watchdog interval began before the NULL event at 417.943349, so the event occurred too late to explain that watchdog.

## Natural timing and guard controls

| Directory | Conditions | Target markers | Observed outcome |
|---|---|---:|---|
| `results/host-probe-natural-r1` | Eight single-CPU LLCs; original capacity; no delay; eight workers | 0 | `bash[231392] failed to run for 25.102s` |
| `results/nested-probe-controlled-r1` | Two LLCs; capacity 64; 10000 delay iterations | 1 | Direct NULL-pop marker at 417.943349 |
| `results/nested-guard-controlled-r1` | Guard with the same delay and capacity harness | 0 | 26.318 s watchdog |
| `results/nested-guard-controlled-r2` | Repeated guard run | 0 | int3/panic in `sched_balance_update_blocked_averages` |
| `results/nested-probe-controlled-r2` | Post-use observation point | 0 | Cancelled during slow guest initialization; startup logs only |

The natural run tested the original timing without the delay patch. The guard runs tested a build that checked the pop result before use. The post-use run ended before the scheduler completed initialization, leaving the behavior after `taskc->pid` unobserved.

## Interference and exclusions

- With two CPUs and ATQ capacity 2, `scx_atq_insert()` returned `-ENOSPC (-28)` during startup. Capacity 64 removed this failure from the controlled experiment.
- The topology with `maxcpus=8` and two online CPUs triggered `non-existent DSQ 0x0`. Its logs are stored separately from the valid two-CPU topology.
- Similar watchdogs occurred with ATQ enabled and disabled, including static CPU-only workloads. These earlier logs document a shared symptom across scheduler configurations.
- The ATQ vtime insertion path leaves the `atq enq/reenq` counters at zero, so zero counters can accompany execution of this path.

Per-run files are indexed in `results/README.md`. The affinity-widening experiments have their own `p2dq_affinity_widen/` directory and evidence trail.

## Artifacts

- Guard and probe patches: `src/atq-null-{guard,probe}.patch`
- Timing and capacity harnesses: `src/atq-delay-10000.patch`, `src/atq-capacity-64-harness.patch`
- Build scripts: `scripts/build-delayed.sh`, `scripts/build-harness.sh`
- Nested experiment runners: `scripts/run-nested-atq-experiment.sh`, `scripts/nested-atq-experiment.sh`
- Build logs: `build/probe-harness-build.log`, `build/guard-harness-build.log`

Each run directory retains its console, trace, scheduler log, topology, arguments, binary hash, and exit status when the runner produced them.
