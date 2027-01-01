@moduledoc """
cargo-path-escape: refuse a Cargo manifest whose `path = "…"` leaves the
repository. CI checks out one repository, so a dependency on a sibling
checkout (`path = "../tameshi"`) is absent there and cargo fails before it
builds anything, under a message about a missing manifest. galho's Test gate
was red on `../tameshi` and `../engenho/engenho-controllers` for every run
from 2026-11-12 (run 46400702252). The refusal names each manifest, line and
path, so the fix (a registry or pinned git dependency) is the first thing read.
"""

use("koutei", %i[fail summary])
use("moji", %i[lines trim])
use("retsu", %i[enumerate flat_map])
use("shisutemu", [:stdout_of])

@doc """
escapes?: Whether a path written in the manifest at `manifest` resolves
outside the repository root.

    escapes?("Cargo.toml", "../tameshi") #=> true
    escapes?("crates/a/Cargo.toml", "../b") #=> false
    escapes?("crates/a/Cargo.toml", "../../../x") #=> true
    escapes?("Cargo.toml", "/abs/x") #=> true
"""
def escapes?(manifest, path)
  if starts_with?(path, "/")
    true
  else
    start = count(split(manifest, "/")) - 1
    walk = reduce(
      fn(acc, seg)
        if acc[:out]
          acc
        elsif seg == ".."
          if acc[:depth] == 0
            {depth: 0, out: true}
          else
            {depth: acc[:depth] - 1, out: false}
          end
        elsif seg == "." or seg == ""
          acc
        else
          {depth: acc[:depth] + 1, out: false}
        end
      end,
      {depth: start, out: false},
      split(path, "/")
    )
    walk[:out]
  end
end

@doc """
paths_on: Every value a line assigns to a `path` key; a comment line has none.
"""
def paths_on(line)
  if starts_with?(trim(line), "#")
    []
  else
    pieces = split(line, "path")
    flat_map(
      range(1, count(pieces)),
      fn(i)
        before = pieces[i - 1]
        boundary = before == "" or
          any?((c) -> ends_with?(before, c), [" ", "{", ",", "\t"])
        rest = trim(pieces[i])
        if boundary and starts_with?(rest, "=")
          value = trim(join(drop(1, split(rest, "=")), "="))
          if starts_with?(value, "\"")
            [retsu::first(split(join(drop(1, split(value, "\"")), "\""), "\""))]
          else
            []
          end
        else
          []
        end
      end
    )
  end
end

@doc """
escaping: Every path in one manifest's text that leaves the repository, as
`{manifest:, line:, path:}`.
"""
def escaping(manifest, text)
  flat_map(
    enumerate(lines(text)),
    fn(e)
      map(
        (p) -> {manifest:, line: e[0] + 1, path: p},
        filter((p) -> escapes?(manifest, p), paths_on(e[1]))
      )
    end
  )
end

@doc """
main: Fails when a Cargo manifest depends on a path outside this repository.
"""
def main()
  manifests = filter(
    (p) -> p == "Cargo.toml" or ends_with?(p, "/Cargo.toml"),
    lines(stdout_of(exec_capture("git", "ls-files")))
  )
  found = flat_map(manifests, (m) -> escaping(m, read_file(m)))
  map(
    fn(f)
      write_stdout(
        unlines(
          [
            "::error file=#{f[:manifest]},line=#{f[:line]}::path \"#{f[:path]}\" leaves the repository; CI checks out this repository alone"
          ]
        )
      )
    end,
    found
  )
  summary(
    unlines(
      [
        "### cargo path escape",
        "",
        "#{count(manifests)} manifest(s), #{count(found)} path(s) outside the repository"
      ]
    )
  )
  if found != []
    fail(
      "#{count(found)} Cargo path dependency(ies) leave the repository: use a registry version or a git dependency pinned to a rev"
    )
  end
end

test "a sibling checkout escapes, a workspace member does not"
  text = unlines(
    [
      "[dependencies]",
      "tameshi = { path = \"../tameshi\" }",
      "# old = { path = \"../old\" }",
      "galho-types = { path = \"crates/galho-types\" }",
      "engenho-controllers = { path = \"../engenho/engenho-controllers\" }"
    ]
  )
  assert map((f) -> [f[:line], f[:path]], escaping("Cargo.toml", text)) ==
    [[2, "../tameshi"], [5, "../engenho/engenho-controllers"]]
end

test "a member may reach a sibling member but not past the root"
  text = unlines(
    [
      "acervo = { path = \"../acervo\" }",
      "x = { version = \"1\", path = \"../../../x\" }"
    ]
  )
  assert map((f) -> f[:path], escaping("crates/galho-cli/Cargo.toml", text)) ==
    ["../../../x"]
end

test "a key that only ends in path is not a path"
  assert paths_on("rpath = \"../x\"") == []
  assert paths_on("[lib]") == []
  assert paths_on("path=\"src/lib.rs\"") == ["src/lib.rs"]
end

test "an absolute path escapes"
  assert escaping("Cargo.toml", "a = { path = \"/home/x/a\" }") != []
end
