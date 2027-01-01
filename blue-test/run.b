use("koutei", %i[annotate fail input_lines lines_of mark output summary])

use("shisutemu", %i[status_of stderr_of stdout_of])

@doc """
targets: What to test: the paths the caller names, or this directory.
"""
def targets()
  given = input_lines("paths")
  if given == []
    ["."]
  else
    given
  end
end

@doc """
count_in: The number in front of a word in a totals line, 0 when the word is not there.

    count_in("3 passed, 1 failed", "failed") #=> 1
"""
def count_in(line, word)
  fields = split(trim(line), " ")
  at = field_starting(fields, word)
  if at.nil? or at == 0
    0
  else
    to_int(replace(replace(fields[at - 1], ",", ""), ":", "")) or 0
  end
end

@doc """
field_starting: The place of the first field that starts with a word, or nil.

    field_starting(%w[3 passed], "pass") #=> 1
"""
def field_starting(xs, word)
  hits = filter((i) -> starts_with?(xs[i], word), range(0, length(xs)))
  if hits == []
    nil
  else
    hits[0]
  end
end

@doc """
totals_line: The last line of a run that holds its totals, or an empty text.

    totals_line("") #=> ""
"""
def totals_line(text)
  hits = filter(
    (l) -> contains?(l, " passed, ") and contains?(l, " failed"),
    lines_of(text)
  )
  if hits == []
    ""
  else
    hits[length(hits) - 1]
  end
end

@doc """
run_target: Runs one target's tests, with an annotation for each that fails.
"""
def run_target(target)
  cap = exec_capture("blue", "test", target)
  text = join_lines([stdout_of(cap), stderr_of(cap)])
  map(
    (l) -> annotate("error", trim(l), [["title", "blue test #{target}"]]),
    filter((l) -> starts_with?(trim(l), "FAIL "), lines_of(text))
  )
  last = totals_line(text)
  {
    target:,
    ok: status_of(cap) == 0,
    passed: count_in(last, "passed"),
    failed: count_in(last, "failed"),
    totals: last
  }
end

@doc """
row: One target as a row of the summary.
"""
def row(r)
  "| #{mark(r[:ok])} | `#{r[:target]}` | #{r[:passed]} | #{r[:failed]} |"
end

@doc """
main: Tests every target, and fails when one does.
"""
def main()
  results = map(run_target, targets)
  passed = reduce((acc, r) -> acc + r[:passed], 0, results)
  failed = reduce((acc, r) -> acc + r[:failed], 0, results)
  broken = filter((r) -> not r[:ok], results)
  output("passed", passed)
  output("failed", failed)
  summary(
    join(
      append(
        [
          "### blue test",
          "",
          "| | target | passed | failed |",
          "|---|---|---|---|"
        ],
        map(row, results)
      ),
      line_break
    )
  )
  if broken != []
    fail(
      "blue test: #{failed} failed in #{length(broken)} target(s): #{join(map((r) -> r[:target], broken), ", ")}"
    )
  end
end
