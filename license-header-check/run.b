@moduledoc """
license-header-check: every source file carries an SPDX-License-Identifier
header for the required license, in its first 20 lines. A file that a caixa
manifest pins as upstream is skipped: a `*caixa.lisp` whose package
`:repository` lies outside pleme-io declares each `{:path "P" :sha256 "H"}`
entry a verbatim upstream file, and upstream files carry upstream's license
text, never a pleme-io header. The gate failed every file of six upstream
mirrors (caixa-anyhow: 37 of 37). A pleme-io caixa pins nothing as upstream,
and a file no manifest pins is still checked.
"""

use("koutei", %i[fail input_or output summary])
use("moji", %i[includes lines strip_prefix trim])
use("retsu", [:flat_map])

@doc """
upstream_repository?: Whether a caixa manifest names a package repository
outside pleme-io; a manifest that names none is not upstream.
"""
def upstream_repository?(manifest)
  pieces = split(manifest, ":repository \"")
  if count(pieces) < 2
    false
  else
    repository = retsu::first(split(pieces[1], "\""))
    not starts_with?(repository, "https://github.com/pleme-io/")
  end
end

@doc """
pinned_paths: The paths a manifest pins by content, each `{:path "P"` followed
by its `:sha256`.
"""
def pinned_paths(manifest)
  flat_map(
    drop(1, split(manifest, "{:path \"")),
    fn(chunk)
      parts = split(chunk, "\"")
      rest = join(drop(1, parts), "\"")
      if starts_with?(trim(rest), ":sha256 \"")
        [retsu::first(parts)]
      else
        []
      end
    end
  )
end

@doc """
upstream_paths: Every path an upstream manifest pins; a pleme-io manifest
pins none.
"""
def upstream_paths(manifests)
  flat_map(filter(upstream_repository?, manifests), pinned_paths)
end

@doc """
has_header?: Whether the first 20 lines name the license as SPDX, `Licensed
under`, or `License:`.

    has_header?("// SPDX-License-Identifier: MIT", "MIT") #=> true
    has_header?("fn x() {}", "MIT") #=> false
"""
def has_header?(text, license)
  head = take(20, lines(text))
  any?(
    fn(l)
      includes(l, "SPDX-License-Identifier: #{license}") or
        includes(l, "Licensed under #{license}") or
        includes(l, "License: #{license}")
    end,
    head
  )
end

@doc """
in_scope?: Whether a path is a source file of a listed extension outside every
excluded prefix.

    in_scope?("src/a.rs", ["rs"], ["target"]) #=> true
    in_scope?("target/a.rs", ["rs"], ["target"]) #=> false
    in_scope?("README.md", ["rs"], []) #=> false
"""
def in_scope?(path, extensions, excludes)
  any?((e) -> ends_with?(path, ".#{e}"), extensions) and
    not any?((x) -> path == x or starts_with?(path, "#{x}/"), excludes)
end

@doc """
verdict: The files the gate scans, those an upstream manifest pins, and those
still missing a header. `files` is a list of `{path:, text:}`, `manifests` a
list of manifest texts.
"""
def verdict(files, manifests, license)
  upstream = upstream_paths(manifests)
  scanned = filter((f) -> not member?(f[:path], upstream), files)
  {
    scanned: map((f) -> f[:path], scanned),
    upstream: filter((f) -> member?(f[:path], upstream), files),
    missing: map(
      (f) -> f[:path],
      filter((f) -> not has_header?(f[:text], license), scanned)
    )
  }
end

@doc """
words_of: The words of a text.

    words_of("rs  ts") #=> ["rs", "ts"]
"""
def words_of(text)
  filter((w) -> w != "", split(text, " "))
end

@doc """
main: Fails when a source file of ours lacks its license header. Files taken from upstream are skipped.
"""
def main()
  license = input_or("license", "MIT")
  extensions = words_of(input_or("extensions", "rs ts js py rb sh"))
  excludes = words_of(
    input_or("exclude-paths", "target node_modules .git vendor dist build")
  )
  paths = filter(
    (p) -> in_scope?(p, extensions, excludes),
    map((p) -> strip_prefix(p, "./"), walk_dir("."))
  )
  files = map((p) -> {path: p, text: read_file(p)}, paths)
  manifests = map(read_file, glob("*caixa.lisp"))
  v = verdict(files, manifests, license)
  missing = count(v[:missing])
  output("files-scanned", count(v[:scanned]))
  output("missing-count", missing)
  output("upstream-skipped", count(v[:upstream]))
  map((p) -> write_stdout(unlines(["MISSING #{p}"])), v[:missing])
  summary(
    unlines(
      [
        "### SPDX header sweep",
        "",
        "| scanned | upstream skipped | missing |",
        "|---|---|---|",
        "| #{count(v[:scanned])} | #{count(v[:upstream])} | #{missing} |"
      ]
    )
  )
  if missing > 0
    fail("#{missing} file(s) missing SPDX-License-Identifier: #{license}")
  end
end

@doc """
anyhow_manifest: A manifest of a package taken from upstream, for the tests.
"""
def anyhow_manifest()
  unlines(
    [
      "(defcaixa :name \"anyhow\"",
      " :package {:repository \"https://github.com/dtolnay/anyhow\"}",
      " :files [{:path \"src/lib.rs\"",
      "   :sha256 \"d03b\"",
      "   :body \"//! {:path \\\"fake.rs\\\"\"}",
      "  {:path \"build.rs\"",
      "   :sha256 \"9e1f\"}])"
    ]
  )
end

@doc """
own_manifest: A manifest of a package of ours, for the tests.
"""
def own_manifest()
  unlines(
    [
      "(defcaixa :name \"core\"",
      " :package {:repository \"https://github.com/pleme-io/core\"}",
      " :files [{:path \"src/lib.rs\" :sha256 \"aa\"}])"
    ]
  )
end

@doc """
tree: A small tree of files, for the tests.

    length(tree) #=> 4
"""
def tree()
  [
    {path: "src/lib.rs", text: "//! upstream"},
    {path: "build.rs", text: "fn main() {}"},
    {path: "tests/smoke.rs", text: "#[test] fn t() {}"},
    {
      path: "src/own.rs",
      text: join_lines(["// SPDX-License-Identifier: MIT", "fn x() {}"])
    }
  ]
end

test "an upstream manifest's pinned files are skipped, every other file is checked"
  v = verdict(tree, [anyhow_manifest], "MIT")
  assert map((f) -> f[:path], v[:upstream]) == %w[src/lib.rs build.rs]
  assert v[:scanned] == %w[tests/smoke.rs src/own.rs]
  assert v[:missing] == ["tests/smoke.rs"]
end

test "a pleme-io caixa pins nothing as upstream, so its files are all checked"
  v = verdict(tree, [own_manifest], "MIT")
  assert v[:upstream] == []
  assert v[:missing] == %w[src/lib.rs build.rs tests/smoke.rs]
end

test "with no manifest the gate is the plain sweep"
  v = verdict(tree, [], "MIT")
  assert count(v[:scanned]) == 4
  assert count(v[:missing]) == 3
end

test "a path quoted inside a pinned body is not a pin"
  assert not member?("fake.rs", pinned_paths(anyhow_manifest))
end

test "a header past line 20 does not count"
  text = unlines(
    append(map((_) -> "//", range(0, 20)), ["// SPDX-License-Identifier: MIT"])
  )
  assert not has_header?(text, "MIT")
  assert has_header?("// SPDX-License-Identifier: MIT OR Apache-2.0", "MIT")
end

test "an entry with no content pin is not upstream"
  manifest = join(
    [
      ":repository \"https://github.com/dtolnay/anyhow\"",
      "{:path \"a.rs\" :size 1}",
      "{:path \"b.rs\" :sha256 \"ff\"}"
    ],
    " "
  )
  assert pinned_paths(manifest) == ["b.rs"]
  assert upstream_repository?(manifest)
  assert not upstream_repository?("(defcaixa :name \"x\")")
end
