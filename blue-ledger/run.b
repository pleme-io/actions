use("koutei", %i[fail summary])

use("shisutemu", %i[status_of stderr_of stdout_of])

@doc """
plan: What the ledger step does for a ledger path, a program and a base: `:absent` when the repository keeps no ledger, else the command that judges it.

    plan(false, "gen/test-beside.b", "abc") #=> :absent
    plan(true, "gen/test-beside.b", "abc") #=> ["blue", "run", "--quiet", "gen/test-beside.b", "--", "ratchet", "abc"]
"""
def plan(present, program, base)
  if present
    ["blue", "run", "--quiet", program, "--", "ratchet", base]
  else
    :absent
  end
end

@doc """
verdict_line: The summary line for a ledger and the judging run's status.

    verdict_line("gen/test-beside.baseline", 0) #=> "✅ gen/test-beside.baseline holds or shrinks"
    verdict_line("gen/test-beside.baseline", 1) #=> "❌ gen/test-beside.baseline grew without a receipt"
"""
def verdict_line(ledger, status)
  if status == 0
    "✅ #{ledger} holds or shrinks"
  else
    "❌ #{ledger} grew without a receipt"
  end
end

@doc """
main: Compares the ledger with the base branch. It fails when recorded debt rose without a receipt.
"""
def main()
  ledger = getenv("LEDGER", "gen/test-beside.baseline")
  step = plan(
    path_exists(ledger),
    getenv("PROGRAM", "gen/test-beside.b"),
    getenv("BASE", "")
  )
  if step == :absent
    summary("➖ no ledger at #{ledger}")
  else
    cap = exec_capture(*step)
    write_stdout(stdout_of(cap))
    write_stderr(stderr_of(cap))
    summary(verdict_line(ledger, status_of(cap)))
    if status_of(cap) != 0
      fail(
        "ledger: #{ledger} rose against #{getenv("BASE", "")} without a receipt"
      )
    end
  end
end

test "a repository with no ledger is passed, and one with a ledger is judged against its base"
  assert plan(false, "gen/test-beside.b", "abc") == :absent
  assert plan(true, "p.b", "") ==
    ["blue", "run", "--quiet", "p.b", "--", "ratchet", ""]
end

test "the verdict line names the ledger and whether it held"
  assert contains?(verdict_line("x", 0), "✅")
  assert contains?(verdict_line("x", 2), "❌")
end
