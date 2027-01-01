use("deeta", [:json_at])

use(
  "koutei",
  %i[annotate fail input_lines input_or lines_of mark output summary]
)

use("shisutemu", [:stdout_of])

@doc """
rungs: The rungs of the blueshift, loosest first.

    rungs[0] #=> "dynamic"
"""
def rungs()
  %w[dynamic annotated checked restricted]
end

@doc """
rank: How high a rung is, -1 for a word that is not one.

    rank("annotated") #=> 1
    rank("none") #=> -1
"""
def rank(rung)
  hits = filter((i) -> rungs[i] == rung, range(0, length(rungs)))
  if hits == []
    -1
  else
    hits[0]
  end
end

@doc """
files: The files to read: the ones the caller names, or every blue file git knows.
"""
def files()
  given = input_lines("paths")
  if given == []
    lines_of(stdout_of(exec_capture("git", "ls-files", "--", "*.b")))
  else
    given
  end
end

@doc """
reading: Where one file stands, and the first thing that holds it back.
"""
def reading(file)
  r = json_parse(stdout_of(exec_capture("blue", "shift", "--json", file)))
  held = json_at(r, "holding_back") or []
  first_held = if held == []
    nil
  else
    held[0]
  end
  {
    file:,
    rung: json_at(r, "rung") or "dynamic",
    typed: json_at(r, "typed"),
    total: json_at(r, "total"),
    line: if first_held.nil?
      nil
    else
      json_at(first_held, "line")
    end,
    why: if first_held.nil?
      nil
    else
      json_at(first_held, "detail")
    end
  }
end

@doc """
below?: Whether a file stands under the floor.

    below?({rung: "dynamic"}, "checked") #=> true
"""
def below?(r, floor)
  rank(r[:rung]) < rank(floor)
end

@doc """
row: One file as a row of the summary.
"""
def row(r, floor)
  "| #{mark(not below?(r, floor))} | `#{r[:file]}` | #{r[:rung]} | #{r[:typed]}/#{r[:total]} |"
end

@doc """
lowest: The lowest rung any file stands on.

    lowest([{rung: "checked"}, {rung: "annotated"}]) #=> "annotated"
"""
def lowest(results)
  reduce(
    fn(acc, r)
      if rank(r[:rung]) < rank(acc)
        r[:rung]
      else
        acc
      end
    end,
    "restricted",
    results
  )
end

@doc """
main: Reads where every file stands, and fails when one is under the floor.
"""
def main()
  floor = input_or("floor", "dynamic")
  if rank(floor) < 0
    fail("floor #{floor} is not a rung; the rungs are #{join(rungs, ", ")}")
  end
  results = map(reading, files)
  short = filter((r) -> below?(r, floor), results)
  map(
    fn(r)
      annotate(
        "error",
        "#{r[:file]} is #{r[:rung]}, below the floor #{floor}: #{r[:why]}",
        [["file", r[:file]], ["line", r[:line]], %w[title blueshift]]
      )
    end,
    short
  )
  output("lowest", lowest(results))
  output("below-floor", length(short))
  summary(
    join(
      append(
        [
          "### blueshift (floor: #{floor})",
          "",
          "| | file | rung | typed |",
          "|---|---|---|---|"
        ],
        map((r) -> row(r, floor), results)
      ),
      line_break
    )
  )
  if short != []
    fail("blueshift: #{length(short)} file(s) below the floor #{floor}")
  end
end
