# terminal-bench/wal-replay-recovery

Rebuild the committed key-value state of a crashed store from its write-ahead
log.

The agent is given a directory of WAL segments containing CRC-checked binary
records, plus a specification of four recovery rules, and must produce a
recovered state file and a recovery report. A smaller sample log with known
correct outputs ships alongside so the implementation can be self-verified
before it is run on the graded log.

## What makes it hard

The record format is simple. The difficulty is that the recovery rules each
contradict what a straightforward sequential scan produces:

- A torn (checksum-failing) record invalidates **the rest of its segment**,
  rather than being skipped over.
- Transaction outcomes are only knowable after every segment has been read,
  because a transaction may BEGIN and COMMIT in different segments.
- Surviving records apply in **LSN order**, which the corpus deliberately puts
  at odds with physical file order for one key.

These interact. Treating the tear in `seg-00002.wal` as a skippable record
strands a COMMIT and a whole transaction on the wrong side of it, which changes
three separate keys — only one of which belongs to the corrupt record itself.

## Layout

```
environment/data/wal/      graded log, mounted at /app/wal
environment/data/sample/   sample log + expected outputs, at /app/sample
solution/wal_recover.py    reference implementation
tests/test_outputs.py      per-rule assertions plus exact golden comparison
tests/data/                golden state and report for the graded log
```

## Verification

`tests/test_outputs.py` compares `/app/state.json` against a golden state and
checks every field of `/app/recovery_report.json`. It also asserts each recovery
rule independently, so a failing run identifies the rule that was broken rather
than only reporting a diff.
