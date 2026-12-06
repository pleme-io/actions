# job-selection-lint

Assert **which jobs run** for a table of inputs.

## Why

On 2026-08-17 `pleme-io/graphql-synthesizer` ran `cargo-auto-release`. The run
reported **success**. `bump` bumped, tagged and pushed; `ship` was **skipped**;
the crate was never published; and nothing anywhere said so. The condition:

```yaml
if: needs.bump.outputs.bumped == 'true' && !github.event.repository.private
```

That expression is correct, well-typed, and does exactly what it says — the repo
was private, and publishing from a private repo is deliberately forbidden. The
problem was never the condition. It was that **nobody had written down which
jobs must run for a given input**, so a deliberate no-publish and a broken
no-publish produced the same green tick.

Three testing layers exist for GitHub Actions and the fleet was running two:

| Layer | Tests | Tool | Catches this? |
|---|---|---|---|
| Unit | the action's own logic | `run.test.tlisp` + `tatara-script --test` | **no** — the condition is not in any action's code |
| Static | workflow YAML validity | `actionlint` | **no** — the expression is valid |
| **Behavioural** | **which jobs select** | **this** | **yes** |

## What it checks

| Finding | Meaning |
|---|---|
| `NEVER` | a job that selects in **no** case — it can never run, and that looks exactly like a job that works. **The headline check.** |
| `NOT-RUN` | a job the table expects to run that did not select |
| `RAN` | a job the table expects to skip that selected |
| `STALE` | the table names a job the workflow does not have — an assertion about nothing, reading as if it asserts something |
| `EVAL` | the condition uses a construct outside the supported subset |
| `SWITCH` | a workflow that reads `vars.PLEME_CI` runs a job while the variable is unset, or selects other jobs with the workflow in `PLEME_CI_ON` than with CI on |

Jobs no case mentions are reported as **unasserted** without failing. Silence
about a job is not a claim about it.

## The case table

TSV: `name` · `context (k=v;k=v)` · `expect-run (csv)` · `expect-skip (csv)`

```
public-bump	github.actor=human;github.event.repository.private=false;needs.bump.outputs.bumped=true	bump,ship	drip
```

A context path a case does not declare is an **error**, not an empty string.
GitHub itself would yield empty — but for an oracle that silently turns an
incomplete case into a confident verdict, which is how a table drifts out from
under the workflow it claims to cover.

An empty value (`needs.bump.outputs.bumped=`) models a **skipped** upstream job,
which is a distinct state from `false`.

## Fidelity, and its limits

Modelled: `!` `&&` `||` `==` `!=`, parentheses, string literals, `true`/`false`,
context paths, the four status functions, an absent `if:`, `${{ }}` wrapping,
and **needs-propagation**, GitHub's rule: a condition that names no status
function gets an implicit `success()`, so it is skipped with any job it needs; a
condition that names **any** of `always()`, `success()`, `failure()`,
`cancelled()` gets none and is evaluated as written. A status function counts
only as a token of the expression, never as text inside a string literal. An
explicit `success()` is `false` while a needed job did not run, whatever the case
declares; once every need ran, the case supplies it, because whether they
succeeded is not modelled. Each job is decided once, after all of its needs, so
the verdict never depends on the order jobs appear in the file. A need that is
not a job, or a needs cycle, is an error.

Until 2026-09-19 only `always()` lifted needs-propagation. substrate's
rust-auto-release `bump` (`!cancelled() && (…test passed or was waived…)`) runs
past a skipped `test` on GitHub, so it carried a no-op `always() &&` for this
linter alone.

**Modelled calls:** `contains(list-or-string, value)` (case-insensitive, as GitHub) and `fromJSON(string)`, enough for the fleet CI switch. `||` and `&&` yield an operand, as GitHub does, so `vars.X || '[]'` is the fallback.

**The CI switch.** A row that does not name `vars.PLEME_CI`, `vars.PLEME_CI_ON` or `github.workflow` reads them as CI on (`on`, empty, `caller`). For a workflow that reads `vars.PLEME_CI`, every row is also run with the variable unset (no job may select) and unset with `["caller"]` in `PLEME_CI_ON` (the on selection again).

**Refused, deliberately:** `startsWith()`, `hashFiles()`
and every other function. They are an error naming the construct, never a
guess — including when a case declares a context key of the same name, which
would otherwise evaluate the call as that value and be confidently wrong.

**Not modelled:** matrix expansion, `continue-on-error`, reusable-workflow
`with:` propagation into a called workflow's own conditions, concurrency
cancellation, and any ancestor beyond a job's direct `needs:` (whether GitHub's
job-level status checks consult indirect ancestors is not modelled). A job
selected here can still be skipped at runtime by something in that list.

This evaluates the workflow **as written**. It is not a runner and does not
prove a job succeeds — only that it is reachable and selected when it should be.

## Verification

21 unit tests (`run.test.tlisp`). One of them checks the fixture
`cases/waived-gate.yml` against `cases/waived-gate.cases.tsv`; under the
always()-only model its `gate-waived` row reports `bump` NOT-RUN. All three
finding classes were red-run against the real `cargo-auto-release.yml`:

- every case private → `ship` and `drip` both reported `NEVER` — the
  graphql-synthesizer situation, caught mechanically
- a case expecting `ship` to run on a private repo → `NOT-RUN`
- a table naming `publishh` → `STALE`

## Where the tables live

**Next to the workflow they describe, as `<workflow>.cases.tsv` — never in this
repo.** A table kept beside the action would go stale the first time someone
edited a condition in a repo they never opened; co-located, the workflow edit
and the table edit land in the same PR and this check fails in the same repo.

Point `workflow-dir` at the directory and every `<workflow>.cases.tsv` beside
its `<workflow>.yml` is discovered and checked. **Adding a table is the whole
act of adding coverage** — a hand-listed matrix would be a second place to
remember, and the table nobody added to it is indistinguishable from one that
passes. Discovery finding nothing is a failure, not a pass.

Live in `substrate/.github/workflows/job-selection-selftest.yml`, one step, no
matrix: **18 workflows, 64 jobs, 98 cases, 0 violations** — the whole release
family plus `pre-merge-gate`.

Red-run against realistic regressions rather than assumed: changing
`pre-merge-gate`'s publishability toggle from `== 'true'` to `== 'enabled'` — a
value no caller sends — yields three `NOT-RUN` findings and the `NEVER`
headline; a directory with no tables exits 2.
