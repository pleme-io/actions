@moduledoc """
flake-check-plan: deal a flake's checks into the shards CI builds them in, by
weight. A round-robin deal by name put three of blue's workspace `cargo test`
checks in one shard and none in another: the slowest shard of each green land
took 97 to 144 minutes while another took 5 (blue land runs 45361016332 to
46421242057). Each check here has a weight, and each goes to the shard with the
least weight so far, heaviest first, so the heavy checks spread before the
light ones fill around them. A shard that would hold no check is left out,
because an empty `only` builds the whole flake.
"""

use("junjo", [:sort])
use("kazu", %i[max min])
use("koutei", %i[annotate input_or output summary])
use("moji", [:pad_left])

use("retsu", %i[enumerate first])

@doc """
weighed: A check's name and its weight: `heavy` when the flake marks it heavy,
else 1.

    weighed(["a", true], 40) #=> {name: "a", weight: 40}
    weighed(["b", false], 40) #=> {name: "b", weight: 1}
"""
def weighed(pair, heavy)
  weight = if pair[1]
    heavy
  else
    1
  end
  {name: pair[0], weight:}
end

@doc """
heaviest_first: Checks ordered by weight, heaviest first, and by name within a
weight, so the same flake always deals the same way.

    map((c) -> c[:name], heaviest_first([{name: "b", weight: 1}, {name: "z", weight: 9}, {name: "a", weight: 1}])) #=> ["z", "a", "b"]
"""
def heaviest_first(checks)
  sort_keyed(
    (c) -> "#{pad_left(to_s(1_000_000 - c[:weight]), 7, "0")} #{c[:name]}",
    checks
  )
end

@doc """
lightest: The index of the shard with the least weight; the first such on a tie.

    lightest([3, 1, 1]) #=> 1
    lightest([0]) #=> 0
"""
def lightest(loads)
  least = reduce((m, l) -> min(m, l), first(loads), loads)
  first(filter((i) -> loads[i] == least, map(first, enumerate(loads))))
end

@doc """
deal: The checks dealt into `n` shards, each check to the lightest shard,
heaviest first. The answer is a list of shards, each a list of check names in
the order dealt; a shard that got no check is left out.

    deal([{name: "h1", weight: 40}, {name: "h2", weight: 40}, {name: "l", weight: 1}], 2) #=> [["h1", "l"], ["h2"]]
    deal([{name: "l", weight: 1}], 3) #=> [["l"]]
    deal([], 3) #=> []
"""
def deal(checks, n)
  start = {
    loads: map((_) -> 0, range(0, n)),
    shards: map((_) -> [], range(0, n))
  }
  dealt = reduce(
    fn(acc, c)
      i = lightest(acc[:loads])
      {
        loads: at(acc[:loads], i, (l) -> l + c[:weight]),
        shards: at(acc[:shards], i, (s) -> append(s, [c[:name]]))
      }
    end,
    start,
    heaviest_first(checks)
  )
  filter((s) -> s != [], dealt[:shards])
end

@doc """
at: The list with `f` applied to its item at index `i`.

    at([1, 2, 3], 1, (x) -> x * 10) #=> [1, 20, 3]
"""
def at(xs, i, f)
  map(
    fn(e)
      if first(e) == i
        f(e[1])
      else
        e[1]
      end
    end,
    enumerate(xs)
  )
end

@doc """
plan: The shards as the matrix cargo-ci reads: an index from 1 and the
installables to build, space-separated.

    plan([["a", "b"]], "x86_64-linux") #=> [{index: 1, only: ".#checks.x86_64-linux.a .#checks.x86_64-linux.b"}]
"""
def plan(shards, system)
  map(
    fn(e)
      {
        index: first(e) + 1,
        only: join(map((name) -> ".#checks.#{system}.#{name}", e[1]), " ")
      }
    end,
    enumerate(shards)
  )
end

@doc """
count_of: A whole number of shards from its text, or nil when it is not one
above zero.

    count_of("6") #=> 6
    count_of("0") #=> nil
    count_of("six") #=> nil
"""
def count_of(text)
  n = to_int(text or "")
  if not n.nil? and n > 0
    n
  end
end

@doc """
heavy_expr: The nix function `nix eval --apply` runs over a system's checks:
each check's name, and whether it is heavy, which a substrate workspace
`cargo test` check is (it carries `argv`) and so is a name listed in `heavy`.

    starts_with?(heavy_expr([]), "cs: map") #=> true
"""
def heavy_expr(heavy)
  names = join(map((h) -> json_stringify(h), heavy), " ")
  "cs: map (n: [ n ((cs.${n} ? argv) || builtins.elem n [ #{names} ]) ]) (builtins.attrNames cs)"
end

@doc """
checks_of: The flake's checks for a system, each marked heavy or not. It raises `:eval` when nix cannot read them.
"""
def checks_of(flake, system, heavy)
  cap = exec_capture(
    "nix",
    "eval",
    "--json",
    "#{flake}#checks.#{system}",
    "--apply",
    heavy_expr(heavy)
  )
  if cap.status != 0
    raise(:eval, "nix eval of #{flake}#checks.#{system} failed: #{cap.stderr}")
  end
  json_parse(cap.stdout)
end

@doc """
main: Deals the checks over the shards and writes the plan.
"""
def main()
  system = input_or("system", "x86_64-linux")
  n = count_of(input_or("shards", "6"))
  heavy = count_of(input_or("heavy-weight", "40"))
  if n.nil? or heavy.nil?
    annotate(
      "error",
      "shards and heavy-weight must be whole numbers above zero",
      [%w[title flake-check-plan]]
    )
    exit_with(1)
  end
  listed = filter(
    (l) -> l != "",
    map(trim, split(input_or("heavy", ""), line_break))
  )
  checks = map(
    (p) -> weighed(p, heavy),
    checks_of(input_or("flake", "."), system, listed)
  )
  shards = deal(checks, n)
  output("shards", json_stringify(plan(shards, system)))
  summary(
    unlines(
      append(
        [
          "### flake-check plan",
          "",
          "| shard | checks | heavy |",
          "|---|---|---|"
        ],
        map(
          fn(e)
            names = e[1]
            heavies = filter(
              (c) -> member?(c[:name], names) and c[:weight] > 1,
              checks
            )
            "| #{first(e) + 1} | #{count(names)} | #{join(map((c) -> c[:name], heavies), ", ")} |"
          end,
          enumerate(shards)
        )
      )
    )
  )
end

test "each heavy check gets a shard of its own while there are shards to give"
  heavies = map((i) -> {name: "h#{i}", weight: 40}, range(0, 8))
  lights = map((i) -> {name: "l#{i}", weight: 1}, range(0, 100))
  shards = deal(append(lights, heavies), 10)
  assert map(
    (s) -> count(filter((name) -> starts_with?(name, "h"), s)),
    shards
  ) == [1, 1, 1, 1, 1, 1, 1, 1, 0, 0]
end

test "every check is dealt once, and no shard is empty"
  checks = map((i) -> {name: "c#{i}", weight: i % 3 + 1}, range(0, 23))
  shards = deal(checks, 5)
  names = retsu::flat_map(shards, (s) -> s)
  assert count(names) == 23
  assert sort(names) == sort(map((c) -> c[:name], checks))
  assert every?((s) -> s != [], deal(checks, 40))
  assert count(deal(checks, 40)) == 23
end

test "the same checks in any order deal the same shards"
  checks = [
    {name: "b", weight: 1},
    {name: "h", weight: 40},
    {name: "a", weight: 1},
    {name: "g", weight: 40}
  ]
  assert deal(checks, 3) == deal(reverse(checks), 3)
  assert deal(checks, 3) == [["g"], ["h"], %w[a b]]
end

test "the heaviest shard is no heavier than the lightest plus one check"
  checks = map((i) -> {name: "c#{i}", weight: 1}, range(0, 17))
  sizes = map(count, deal(checks, 4))
  assert reduce((m, s) -> max(m, s), 0, sizes) -
    reduce((m, s) -> min(m, s), 99, sizes) <= 1
end

test "an empty flake plans no shard, never an empty one that builds the whole flake"
  assert plan(deal([], 6), "x86_64-linux") == []
end
