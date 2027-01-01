@moduledoc """
composite-graph-lint: the composite-action call graph of pleme-io/actions,
derived from every `<dir>/action.yml`, holds no cycle and no chain deeper than
`max_depth`. An edge is a `uses:` step naming `./<dir>` or
`pleme-io/actions/<dir>@<ref>`. GitHub stops a job at load with `Composite
action depth exceeded max depth 9` when the nesting passes 9, and a cycle
passes any bound: 4820f1a made `nix-setup` call `tatara-script`, whose nix
fallback calls `nix-setup`, and every job resolving either action failed. The
graph is read from the checkout, because a pull request's `@main` edges resolve
to main and the pull request's own runs cannot exercise them.
"""

use("kazu", [:max])
use("koutei", %i[fail input_or output summary])
use("moji", %i[includes lines strip_prefix strip_suffix trim])
use("retsu", %i[first flat_map])

@doc """
max_depth: The longest chain of composite actions the gate accepts, an action
with no composite step counting 1. GitHub's limit is 9; 6 leaves three levels
of headroom for a caller's own composites above this repository's.
"""
def max_depth()
  6
end

@doc """
uses_value: The value of a `uses:` step line with its quotes and trailing
comment removed, or nil for any other line.

    uses_value("      - uses: ./nix-setup") #=> "./nix-setup"
    uses_value("  # uses: ./x") #=> nil
"""
def uses_value(line)
  t = strip_prefix(trim(line), "- ")
  if starts_with?(t, "uses:")
    v = trim(first(split(trim(strip_prefix(t, "uses:")), " #")))
    replace(replace(v, "'", ""), "\"", "")
  end
end

@doc """
edge_target: The action directory a `uses:` value names inside this
repository, or nil for an action of another repository.

    edge_target("pleme-io/actions/nix-setup@main") #=> "nix-setup"
    edge_target("./tatara-script") #=> "tatara-script"
    edge_target("actions/checkout@v7") #=> nil
"""
def edge_target(value)
  if value.nil?
    nil
  elsif starts_with?(value, "./")
    trim_slash(strip_prefix(value, "./"))
  elsif starts_with?(value, "pleme-io/actions/")
    trim_slash(first(split(strip_prefix(value, "pleme-io/actions/"), "@")))
  end
end

@doc """
trim_slash: A path without the slashes at its end.

    trim_slash("a//") #=> "a"
"""
def trim_slash(path)
  if ends_with?(path, "/")
    trim_slash(strip_suffix(path, "/"))
  else
    path
  end
end

@doc """
targets_of: The distinct in-repository actions a manifest's steps use.
"""
def targets_of(text)
  distinct(
    filter((t) -> t != nil, map((l) -> edge_target(uses_value(l)), lines(text)))
  )
end

@doc """
graph: Each action `{name:, targets:}` from a list of `{name:, text:}`; a
target with no manifest is kept apart as dangling, since it adds no depth.
"""
def graph(manifests)
  names = map((m) -> m[:name], manifests)
  map(
    fn(m)
      ts = targets_of(m[:text])
      {
        name: m[:name],
        targets: filter((t) -> member?(t, names), ts),
        dangling: filter((t) -> not member?(t, names), ts)
      }
    end,
    manifests
  )
end

@doc """
depth_of: The settled depth of an action in a list of `[name, depth]` pairs,
or nil while it is unsettled.
"""
def depth_of(depths, name)
  pair = find(depths, (p) -> first(p) == name)
  if pair.nil?
    nil
  else
    retsu::last(pair)
  end
end

@doc """
child_depth: The depth of the deepest of the targets.

    child_depth([["a", 2]], ["a"]) #=> 2
"""
def child_depth(depths, targets)
  reduce((acc, t) -> max(acc, depth_of(depths, t)), 0, targets)
end

@doc """
settle: Depth of every action whose chain ends, found leaves first; an action
on or above a cycle never settles.
"""
def settle(nodes, depths)
  ready = filter(
    fn(n)
      depth_of(depths, n[:name]).nil? and all_settled?(depths, n[:targets])
    end,
    nodes
  )
  if count(ready) == 0
    depths
  else
    settle(nodes, with_depths(depths, depths, ready))
  end
end

@doc """
with_depths: The depths so far with every ready action one deeper than its deepest target.
"""
def with_depths(acc, depths, ready)
  if count(ready) == 0
    acc
  else
    n = first(ready)
    with_depths(
      append(acc, [[n[:name], 1 + child_depth(depths, n[:targets])]]),
      depths,
      drop(1, ready)
    )
  end
end

@doc """
all_settled?: Whether the depth of every target is known.

    all_settled?([["a", 1]], %w[a b]) #=> false
"""
def all_settled?(depths, targets)
  not any?((t) -> depth_of(depths, t).nil?, targets)
end

@doc """
walk_cycle: From an unsettled action, follow unsettled targets until one
repeats; the cycle is the walk from that action's first visit back to it.
"""
def walk_cycle(nodes, depths, name, path)
  if member?(name, path)
    append(drop(position(name, path), path), [name])
  else
    node = find(nodes, (n) -> n[:name] == name)
    next = find(node[:targets], (t) -> depth_of(depths, t).nil?)
    walk_cycle(nodes, depths, next, append(path, [name]))
  end
end

@doc """
canonical: A closed walk `[a, b, a]` started at its least name, so one cycle
reads the same whichever action the walk entered it from.

    canonical(%w[tatara-script nix-setup tatara-script]) #=> %w[nix-setup tatara-script nix-setup]
"""
def canonical(cycle)
  core = take(count(cycle) - 1, cycle)
  low = first(sort_keyed((x) -> x, core))
  i = position(low, core)
  rotated = append(drop(i, core), take(i, core))
  append(rotated, [first(rotated)])
end

@doc """
deepest_chain: The chain under an action, each step to a target one level
shallower.
"""
def deepest_chain(nodes, depths, name)
  node = find(nodes, (n) -> n[:name] == name)
  d = depth_of(depths, name)
  next = find(node[:targets], (t) -> depth_of(depths, t) == d - 1)
  if next.nil?
    [name]
  else
    append([name], deepest_chain(nodes, depths, next))
  end
end

@doc """
verdict: The graph's actions, edges, dangling edges, cycle (empty when none),
deepest chain, and the chains past `bound`, one per action that heads one.
"""
def verdict(manifests, bound)
  nodes = graph(manifests)
  depths = settle(nodes, [])
  unsettled = filter((n) -> depth_of(depths, n[:name]).nil?, nodes)
  settled = filter((n) -> depth_of(depths, n[:name]) != nil, nodes)
  top = reduce((acc, n) -> max(acc, depth_of(depths, n[:name])), 0, settled)
  head = find(settled, (n) -> depth_of(depths, n[:name]) == top)
  cycle = if count(unsettled) == 0
    []
  else
    canonical(walk_cycle(nodes, depths, first(unsettled)[:name], []))
  end
  deepest = if head.nil?
    []
  else
    deepest_chain(nodes, depths, head[:name])
  end
  {
    actions: count(nodes),
    edges: reduce((acc, n) -> acc + count(n[:targets]), 0, nodes),
    dangling: flat_map(
      nodes,
      (n) -> map((t) -> "#{n[:name]} -> #{t}", n[:dangling])
    ),
    cycle:,
    depth: top,
    deepest:,
    too_deep: map(
      (n) -> deepest_chain(nodes, depths, n[:name]),
      filter((n) -> depth_of(depths, n[:name]) > bound, settled)
    )
  }
end

@doc """
arrow: A chain of actions as a person reads it.

    arrow(%w[a b]) #=> "a → b"
"""
def arrow(chain)
  join(chain, " → ")
end

@doc """
manifest_paths: Every composite action's manifest under a root.
"""
def manifest_paths(root)
  filter(
    fn(p)
      base = path_basename(p)
      (base == "action.yml" or base == "action.yaml") and
        not starts_with?(p, ".git/") and
        includes(p, "/")
    end,
    map((p) -> strip_prefix(p, "#{root}/"), walk_dir(root))
  )
end

@doc """
main: Fails on a cycle of composite actions, on a chain deeper than the bound, and on a root that holds no action.
"""
def main()
  root = input_or("root", ".")
  bound = max_depth
  manifests = map(
    (p) -> {name: path_dirname(p), text: read_file(path_join(root, p))},
    manifest_paths(root)
  )
  v = verdict(manifests, bound)
  cyclic = count(v[:cycle]) > 0
  output("actions-scanned", v[:actions])
  output("edges", v[:edges])
  output("max-depth", v[:depth])
  output("bound", bound)
  output("cycle", arrow(v[:cycle]))
  reason = if v[:actions] == 0
    "no-actions"
  elsif cyclic
    "cycle"
  elsif count(v[:too_deep]) > 0
    "too-deep"
  else
    "ok"
  end
  shown = if cyclic
    arrow(v[:cycle])
  else
    "none"
  end
  output("reason", reason)
  map(
    fn(c)
      write_stdout(unlines(["TOO DEEP #{count(c)} > #{bound}: #{arrow(c)}"]))
    end,
    v[:too_deep]
  )
  map((d) -> write_stdout(unlines(["DANGLING #{d}"])), v[:dangling])
  if cyclic
    write_stdout(unlines(["CYCLE #{arrow(v[:cycle])}"]))
  end
  summary(
    unlines(
      [
        "### Composite action graph",
        "",
        "| actions | edges | deepest | bound | cycle |",
        "|---|---|---|---|---|",
        "| #{v[:actions]} | #{v[:edges]} | #{v[:depth]}: #{arrow(v[:deepest])} | #{bound} | #{shown} |"
      ]
    )
  )
  if reason == "no-actions"
    fail("no action.yml found under #{root}: the graph is empty, not acyclic")
  elsif reason == "cycle"
    fail("composite action cycle: #{shown}")
  elsif reason == "too-deep"
    fail(
      "#{count(v[:too_deep])} composite chain(s) deeper than #{bound} (GitHub stops at 9)"
    )
  end
end

@doc """
manifest: An action that uses others, for the tests.

    manifest("a", [])[:name] #=> "a"
"""
def manifest(name, uses)
  {
    name:,
    text: unlines(
      append(
        ["runs:", "  using: composite", "  steps:"],
        map((u) -> "    - uses: #{u}", uses)
      )
    )
  }
end

test "the 4820f1a cycle is refused and named from where the walk enters it"
  v = verdict(
    [
      manifest("nix-setup", ["pleme-io/actions/tatara-script@main"]),
      manifest(
        "tatara-script",
        %w[pleme-io/actions/nix-setup@main actions/checkout@v7]
      ),
      manifest("blue-setup", ["pleme-io/actions/nix-setup@main"])
    ],
    6
  )
  assert v[:cycle] == %w[nix-setup tatara-script nix-setup]
end

test "a caller above a cycle is not itself the cycle"
  v = verdict(
    [
      manifest("blue-setup", ["./nix-setup"]),
      manifest("nix-setup", ["./tatara-script"]),
      manifest("tatara-script", ["./nix-setup"])
    ],
    6
  )
  assert v[:cycle] == %w[nix-setup tatara-script nix-setup]
end

test "the cycle is named the same whichever action the walk enters first"
  v = verdict(
    [
      manifest("tatara-script", ["pleme-io/actions/nix-setup@main"]),
      manifest("nix-setup", ["pleme-io/actions/tatara-script@main"])
    ],
    6
  )
  assert v[:cycle] == %w[nix-setup tatara-script nix-setup]
end

test "a self edge is a cycle"
  v = verdict([manifest("a", ["./a"])], 6)
  assert v[:cycle] == %w[a a]
end

test "an acyclic graph reports its deepest chain and nothing past the bound"
  v = verdict(
    [
      manifest("checked-run", ["pleme-io/actions/blue-setup@main"]),
      manifest("blue-setup", ["pleme-io/actions/nix-setup@main"]),
      manifest(
        "nix-setup",
        %w[
          pleme-io/actions/sui-cache-probe@main
          DeterminateSystems/nix-installer-action@ef8a
        ]
      ),
      manifest("sui-cache-probe", [])
    ],
    6
  )
  assert v[:cycle] == []
  assert v[:depth] == 4
  assert v[:deepest] == %w[checked-run blue-setup nix-setup sui-cache-probe]
  assert v[:too_deep] == []
end

test "a chain one past the bound is refused, one at the bound is not"
  chain = append(
    map((i) -> manifest("a#{i}", ["./a#{i + 1}"]), range(0, 4)),
    [manifest("a4", [])]
  )
  assert count(verdict(chain, 5)[:too_deep]) == 0
  assert verdict(chain, 4)[:too_deep] == [%w[a0 a1 a2 a3 a4]]
end

test "comments, other repositories and missing actions add no edge"
  text = unlines(
    [
      "# uses: ./nix-setup",
      "    - uses: actions/checkout@v7",
      "    - uses: 'pleme-io/actions/nix-tool@main' # pinned",
      "      uses: \"./tatara-script/\""
    ]
  )
  assert targets_of(text) == %w[nix-tool tatara-script]
  v = verdict([{name: "x", text:}, manifest("nix-tool", [])], 6)
  assert v[:edges] == 1
  assert v[:dangling] == ["x -> tatara-script"]
end
