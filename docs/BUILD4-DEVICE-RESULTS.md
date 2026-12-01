# Build 4 device diagnostic results

The user-reported device journal on 2026-12-01 confirms all eight stages of
the v1.2 Build 4 VIXL diagnostic passed. The 80 synthetic workload cases and
all three timed samples passed their output and buffer checks. This validates
the fixed synthetic kernel on the tested device; commercial game integration
remains unresolved.

The tested build is commit
[`02ba559fc229e7ef43d342ee40882429a9f52057`](https://github.com/sky9662/macos-on-ios-build/commit/02ba559fc229e7ef43d342ee40882429a9f52057),
built by [Actions run 46603095066](https://github.com/sky9662/macos-on-ios-build/actions/runs/46603095066).
The diagnostic retains `com.sky9662.tcmesadiagnostics` and requests no JIT.

## Stage results

| Stage | Result | Detail |
| --- | --- | --- |
| Decoder | PASS | Constructed and destroyed |
| Simulated stack allocation | PASS | 8 KiB stack plus VIXL guard regions |
| Simulator construction | PASS | Stack bounds and initial guest SP checked |
| Single MUL and RET | PASS | Result of 7 x 19 verified |
| Correctness fixtures | PASS | 2,184 existing cases |
| 10,000 call benchmark | PASS | 0.001257 s |
| Circuit state workload correctness | PASS | 80 cases; complete buffers, guards, checksum, x19-x29 and SP |
| Cell update benchmark | PASS | Three samples, every output buffer and guard checked |

## Workload timing

Each sample executes 16 calls x 256 cells x 64 rounds = 262,144 cell updates.
Timing includes register setup, VIXL dispatch and checksum collection. Input
construction, reference computation, output validation and journal writes are
outside the interval.

| Sample | Seconds | Updates per second | Nanoseconds per update |
| --- | ---: | ---: | ---: |
| 1 | 0.057204 | 4,582,637 | 218.2 |
| 2 | 0.040949 | 6,401,667 | 156.2 |
| 3 | 0.036511 | 7,179,872 | 139.3 |

The mean sample duration is **0.044888 s**, matching the journal's END result.
Using 786,432 updates across the three displayed durations gives approximately
**5.84 million updates/s**, or **171.2 ns/update**. These derived values use
rounded journal durations; they are not the arithmetic mean of the separately
rounded throughput values.

The sample times decrease within this run. One short run does not establish
sustained throughput or its cause. These updates belong to an independently
authored state-mixing kernel and cannot be converted into game circuit speed
or frame rate. The 10,000-call result also belongs to a different, much smaller
kernel and should not be used as the workload's throughput measure.

## Integration priorities

No repeat of the eight passed device stages is needed without a regression.
The next integration work requires a supported code-emission and dispatch
contract covering code length and instruction coverage, entry/exit ABI,
data ownership and lifetime, callbacks, threading, and code reuse/invalidation.
Exported wrapper names alone do not establish that contract. The existing
game-packaging gate and validated Mesa/GLES renderer paths remain unchanged.

VIXL directly accesses the trusted fixture's host buffers. The checks validate
this fixed kernel and do not create a memory sandbox for arbitrary game code.
