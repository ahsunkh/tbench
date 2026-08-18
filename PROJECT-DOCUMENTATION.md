# wal-replay-recovery — Terminal-Bench 3 Task

**Author:** Ahsun · **Category:** Software / Databases · **Expert time estimate:** 2 hours

---

## 1. Overview

`terminal-bench/wal-replay-recovery` asks an agent to act as a database
recovery engineer. A key-value store has crashed; its write-ahead log survived
as a set of binary segment files, but the store's own recovery code is gone.
The agent must rebuild the committed state from the log.

Concretely, the agent writes an executable at `/app/wal-recover` that accepts:

```
/app/wal-recover --wal-dir <dir> --state-out <file> --report-out <file>
```

and produces `/app/state.json` (the recovered key-value state) and
`/app/recovery_report.json` (statistics about the recovery).

The binary format is deliberately simple. **All of the difficulty lives in the
recovery rules**, each of which contradicts what a straightforward sequential
scan of the log would produce.

---

## 2. How a Terminal-Bench / Harbor task works

Harbor runs each task as a pair of containers:

- **Environment container** — built from `environment/Dockerfile`. The agent is
  dropped into a shell here with the task's `instruction.md` and the input data.
- **Verifier container** — built from `tests/Dockerfile`, run *after* the agent
  finishes. Declared artifacts are copied across, `tests/test.sh` runs, and the
  reward (1.0 or 0.0) is written to `/logs/verifier/reward.txt`.

Two reference agents validate a task before any real model is used: the
**Oracle**, which runs the author's `solution/solve.sh` and must score 1.0, and
the **nop** agent, which does nothing and must score 0.0. A suite of 22 static
checks (`checks/check-*.sh`) validates structure, metadata, and packaging.

---

## 3. Project structure

```
wal-replay-recovery/
├── task.toml                       metadata, timeouts, resources, declared artifacts
├── instruction.md                  the specification given to the agent
├── README.md                       task overview for reviewers
├── environment/
│   ├── Dockerfile                  debian-slim + python3, no solver tooling
│   └── data/
│       ├── wal/                    the graded log (5 segments)
│       └── sample/                 smaller log + known-correct expected outputs
├── solution/
│   ├── solve.sh                    installs and runs the reference implementation
│   └── wal_recover.py              the Oracle
└── tests/
    ├── Dockerfile                  python:3.13-slim, pytest baked in at build time
    ├── test.sh                     sandboxed verifier entrypoint
    ├── test_outputs.py             per-rule assertions + exact golden comparison
    └── data/                       golden state and report
```

---

## 4. Task design and technical decisions

### 4.1 Binary format

Each segment is a flat sequence of records: a 32-byte little-endian header
(`magic` `WLOG`, `lsn`, `txn_id`, `rec_type`, `flags`, `key_len`, `val_len`,
`crc32`) followed by key bytes and value bytes. `crc32` covers
`header[0:28] + key + value`. Five record types: BEGIN, PUT, DEL, COMMIT, ABORT.

**Decision: keep parsing easy, put the difficulty in semantics.** A format
puzzle would test byte-fiddling patience. The recovery rules test whether the
agent reasons about crash consistency.

### 4.2 The four recovery rules

1. **A tear halts its segment.** At the first invalid record (bad magic, short
   read, CRC mismatch, unknown type), stop and discard every remaining byte —
   do not resynchronize or skip the record. Bytes after a tear are untrustworthy
   even when they happen to parse.
2. **Commit visibility.** Only transactions with a COMMIT and no ABORT apply.
3. **Transactions span segments.** A transaction may BEGIN in one segment and
   COMMIT in a later one, so outcomes cannot be decided in a single pass.
4. **Apply in LSN order**, which the corpus deliberately puts at odds with
   physical file order.

### 4.3 Making the corpus adversarial

**Decision: seed corruption so one missed rule cascades.** A task where a wrong
rule changes one key is easy to stumble into passing. Here:

- The tear in `seg-00002` strands transaction 5's COMMIT *and* the whole of
  transaction 6 behind it. Skipping the bad record and continuing wrongly
  deletes `alpha`, wrongly adds `foxtrot`, and wrongly adds `golf` — three wrong
  keys from one wrong rule, only one of which involves the corrupt record.
- `kilo` is written at LSN 501 in `seg-00003` and LSN 401 in `seg-00004`, so
  file-order implementations yield `from-lsn-401` instead of `from-lsn-501`.
- `seg-00005` ends mid-record, so its transaction never commits and is dropped.

Correct final state is seven keys:
`alpha=1, charlie=3, echo=5, hotel=8, kilo=from-lsn-501, mike=9, november=10`.

**Decision: ship a sample corpus.** `/app/sample` contains a smaller log plus
`expected_state.json` and `expected_report.json`. It exercises every rule, so a
careful agent can self-verify before touching the graded log. This keeps the
task solvable by reasoning rather than by luck.

**Decision: deterministic generation.** The corpus generator uses a hand-rolled
LCG rather than `random`, so output is byte-identical across machines and Python
versions and the corpora are exactly reproducible.

### 4.4 The Oracle

`solution/wal_recover.py` is a ~180-line Python reference implementation:

1. Scan each segment, returning `(records, torn)`; validation is magic, declared
   length present in the file, CRC-32, and known record type. Stop at the first
   failure and mark the segment torn.
2. Collect records from every segment **before deciding anything** — this is
   what makes rule 3 work.
3. One pass computes the durable transaction set (COMMIT minus ABORT); a second
   filters PUT/DEL records down to that set.
4. Sort survivors by `lsn`, breaking ties by discovery order for determinism,
   and fold into a dict.

`solve.sh` installs it to `/app/wal-recover` and runs it against `/app/wal`.

### 4.5 Tests and verification

`tests/test_outputs.py` compares `/app/state.json` against a golden state, and
**additionally asserts each recovery rule in isolation**.

**Decision: per-rule tests, not just a golden diff.** A bare diff tells you an
agent failed; per-rule assertions tell you *which rule it broke*. There are
dedicated tests for keys written after a tear, a DEL stranded behind a tear, an
aborted transaction, a cross-segment commit, the LSN inversion, a committed
delete, and the truncated tail. Each carries an explanatory failure message.

**Decision: harden the verifier.** The scaffolded `test.sh` from `harbor task
init` installs dependencies at verification time, which violates
`check-verifier-tooling-baked.sh`. It was replaced with the pattern used by
`tasks/cli-2ph-simplex`: pytest and `pytest-json-ctrf` are baked into the image
at build time; `/logs/verifier` is `chmod 700` so only root can reach the reward
channel; pytest runs as `nobody` under `prlimit` + `setpriv` with
`--no-new-privs` and all capabilities stripped; and root writes the reward from
pytest's exit code, which the sandboxed child cannot forge. Tests read only the
declared artifacts, so an agent that writes nothing fails cleanly rather than
erroring.

---

## 5. How to run and validate

```bash
export PATH="$HOME/.local/bin:$PATH"     # harbor lives here
cd ~/tbench/terminal-bench

# 22 static checks
for c in checks/check-*.sh; do bash "$c" tasks/wal-replay-recovery; done

# Oracle must score 1.0; nop must score 0.0
harbor run -p tasks/wal-replay-recovery -a oracle --job-name oracle-validation
harbor run -p tasks/wal-replay-recovery -a nop    --job-name nop-validation

# Agent run
harbor run -p tasks/wal-replay-recovery -a terminus-2 -m <model> -k 3
```

`validate.sh` at the project root wraps the first three steps.

---

## 6. Current validation results

Measured by executing the implementations and test assertions directly against
the corpora, on the self-consistent v1 task:

| Check | Result |
|---|---|
| Static checks (`checks/check-*.sh`) | 22 / 22 pass |
| Oracle output against the test suite | 16 / 16 tests pass |
| Deliberately naive implementation (skip-tear + file-order) | 5 tests fail, 4 keys wrong |
| No output at all | non-zero exit → reward 0 |

Separately, on the larger **v2** corpus (§7), rule-by-rule discrimination was
measured by building variant implementations that each violate exactly one rule.
This confirms no rule is decorative — including the three v2-only rules, which
an earlier draft had scoring zero because later bulk traffic overwrote their
effects; dedicated write-once canary keys per rule fixed that.

| Rule violated (v2 corpus, 12,977 keys) | Keys wrong |
|---|---|
| skip tear instead of halting segment | 3125 |
| TRUNCATE treated as single-key delete | 2555 |
| apply in file order, not LSN order | 83 |
| order segments by filename, not generation | 20 |
| no deduplication of replayed LSNs | 20 |
| ignore CHECKPOINT durability | 15 |

---

## 7. Limitations and current state

These are stated plainly rather than worked around.

**No GPT-4o result.** I do not have API access to any GPT-4 family model. The
available key's project returns `model_not_found` for `gpt-4o`, `gpt-4-turbo`,
`gpt-4.1`, `gpt-4o-mini`, and `gpt-4`. **The task has therefore never been run
against GPT-4o, and no GPT-4o failure run, trajectory, or analysis is included
in this submission.** The runner script `run_gpt4.sh` is present and ready, but
its output does not exist and nothing about GPT-4o's behaviour on this task is
claimed here.

**Not yet executed in Harbor.** The development machine's user is not in the
`docker` group, so the Docker socket is unavailable and no Harbor run —
Oracle, nop, or agent — has been performed. The results in §6 were produced by
running the implementations and test assertions directly on the host against
the same corpora. They validate the task's logic, but they are not a substitute
for the Harbor acceptance criterion, and I have not claimed them as one.

**Task directory is mid-revision.** A second, harder version of the task (v2:
segment headers with generation-based ordering, LSN deduplication, CHECKPOINT
durability, prefix TRUNCATE, 60 segments) was developed and measured. Promotion
into the task directory is incomplete: `instruction.md` is the v2 specification
while the data, solution, and tests are still v1, and `[agent].timeout_sec`
(2400) disagrees with the instruction's stated 3600 seconds. **In this state the
task will not pass its own checks.** A complete, self-consistent v1 snapshot is
preserved and is the intended shipping version.

**A calibration note on difficulty.** Before hardening further, I probed the
strongest model available to me by handing it `instruction.md` and asking for a
complete implementation with no tools, no sample corpus, and no iteration. It
solved both v1 and v2 exactly — 0 of 12,977 keys wrong on v2. Since a real
agentic run is *easier* than that probe (the agent also gets the sample corpus
to iterate against), this indicates that adding further specification rules is
not a productive way to increase difficulty for frontier models: implementing a
precise, complete specification is close to a best case for them. The task
discriminates careless implementations strongly, as §6 shows; that is a
different property from discriminating a frontier model.
