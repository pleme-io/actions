@moduledoc """
factory-regen — regenerate one integration from one API spec revision and
describe the result for a pull request.

The spec revision is a commit of the spec repository. When the flake input that
carries the spec snapshots (`source-input`) does not hold this revision yet, the
step builds an overlay of that input with the revision added and generates
against it, so the diff is the real one; the body then says the source is
pending. Every command is argv, never a shell string. The step writes the
pull request body to a file and sets `changed`; the caller opens the pull
request and never merges it.
"""

use("deeta", [:json_at])

use("koutei", %i[fail input input_lines input_or mark output summary truthy?])

use("moji", %i[after_first before_first take_chars trim])

use("retsu", [:first])

use("shisutemu", %i[status_of stderr_of stdout_of])

@doc """
SHELLS: The shells a declared command may not start.
"""
SHELLS = %w[sh bash zsh dash ksh fish csh tcsh]

@doc """
PLACEHOLDERS: The marks a command may hold for what is known only at the run.
"""
PLACEHOLDERS = %w[@SPEC_SHA@ @RELEASE@ @SPEC_FILE@ @SOURCE@]

@doc """
ECO: The pinned eco that this action runs.
"""
ECO = "github:pleme-io/eco/e934a9031580f35bd1201418e97090e49b2139b5"

@doc """
short: the twelve-character name of a spec revision, or head when there is none.

    short("b7900829ed2e133cecba47fb5bc5a4226f8d5695") #=> "b7900829ed2e"
    short(nil) #=> "head"
"""
def short(sha)
  if sha.nil? or sha == ""
    "head"
  else
    take_chars(sha, 12)
  end
end

@doc """
snapshot_of: the path a spec revision takes inside the spec source.

    snapshot_of("b7900829ed2e133c") #=> "specs/b7900829ed2e.yaml"
"""
def snapshot_of(sha)
  "specs/#{short(sha)}.yaml"
end

@doc """
spec_url: the GitHub blob of one spec revision. A revision is the git blob sha of the spec file, the name tend, eco and the snapshots use, so one content has one name whichever commit carried it.

    spec_url("example-org/example-api", "70bb") #=> "https://api.github.com/repos/example-org/example-api/git/blobs/70bb"
"""
def spec_url(repo, sha)
  "https://api.github.com/repos/#{repo}/git/blobs/#{sha}"
end

@doc """
spec_path_in: the spec.path a forge-gen manifest names, or nil when it names none.

    spec_path_in("[iac]") #=> nil
"""
def spec_path_in(text)
  walk = reduce(
    fn(acc, raw)
      line = trim(raw)
      if acc[:found] != nil
        acc
      elsif starts_with?(line, "[")
        {in_spec: line == "[spec]", found: nil}
      elsif acc[:in_spec] and starts_with?(line, "path")
        {in_spec: true, found: before_first(after_first(line, "\""), "\"")}
      else
        acc
      end
    end,
    {in_spec: false, found: nil},
    split(text or "", unlines([""]))
  )
  walk[:found]
end

@doc """
retarget: the manifest with its spec path moved to another snapshot, or nil when the old path is not quoted in it.
"""
def retarget(text, old, new)
  quoted = "\"#{old}\""
  if contains?(text, quoted)
    replace(text, quoted, "\"#{new}\"")
  end
end

@doc """
placeheld: one argument with every placeholder replaced by its value in ctx.

    placeheld("--spec=@SPEC_FILE@", {"@SPEC_FILE@" => "/t/s.yaml"}) #=> "--spec=/t/s.yaml"
"""
def placeheld(arg, ctx)
  reduce((s, p) -> replace(s, p, to_s(get(ctx, p) or "")), arg, PLACEHOLDERS)
end

@doc """
commands_of: the commands a JSON array of argv arrays names, each with its placeholders filled; a refusal when it is not one or a program is a shell.

    commands_of("", {})[:argvs] #=> []
"""
def commands_of(text, ctx)
  doc = if text.nil? or trim(text) == ""
    []
  else
    json_read(text) rescue nil
  end
  if not list?(doc) or not every?((c) -> list?(c) and length(c) > 0, doc)
    {
      refused: "factory-regen: commands must be a JSON array of non-empty argv arrays",
      argvs: []
    }
  else
    shells = filter((c) -> member?(path_basename(to_s(first(c))), SHELLS), doc)
    if shells != []
      {
        refused: "factory-regen: #{first(first(shells))} is a shell; pass the program itself as argv",
        argvs: []
      }
    else
      {
        refused: nil,
        argvs: map((c) -> map((a) -> placeheld(to_s(a), ctx), c), doc)
      }
    end
  end
end

@doc """
lock_rows: each row of a GS v1 generation lock as backend, spec name, spec blake3 and output hash; none when the lock is not one.

    lock_rows({"rows" => [{"backend" => "crossplane", "spec" => {"name" => "a.yaml", "blake3" => "b"}, "output" => "o"}]}) #=> [{backend: "crossplane", spec: "a.yaml", blake3: "b", output: "o"}]
    lock_rows(nil) #=> []
"""
def lock_rows(doc)
  rows = if map?(doc)
    doc["rows"]
  end
  if list?(rows)
    map(
      fn(r)
        {
          backend: json_at(r, "backend"),
          spec: json_at(r, "spec.name"),
          blake3: json_at(r, "spec.blake3"),
          output: json_at(r, "output")
        }
      end,
      rows
    )
  else
    []
  end
end

@doc """
generator_of: the generator a GS v1 lock names, as name@version, or nil.

    generator_of({"generator" => {"name" => "iac-forge", "version" => "0.2.5"}}) #=> "iac-forge@0.2.5"
"""
def generator_of(doc)
  if map?(doc) and map?(doc["generator"])
    "#{doc["generator"]["name"]}@#{doc["generator"]["version"]}"
  end
end

@doc """
title_of: the commit subject of a regeneration.

    title_of({sha: "b7900829ed2e133c", release: "v5.0.42"}) #=> "regen: spec b7900829ed2e (v5.0.42)"
    title_of({sha: "b7900829ed2e133c", release: nil}) #=> "regen: spec b7900829ed2e"
"""
def title_of(r)
  if r[:release].nil? or r[:release] == ""
    "regen: spec #{short(r[:sha])}"
  else
    "regen: spec #{short(r[:sha])} (#{r[:release]})"
  end
end

@doc """
lock_lines: The generator and its lock as rows of the receipt.
"""
def lock_lines(r)
  rows = lock_rows(r[:lock])
  if r[:lock].nil?
    [
      "| lock | ➖ | `#{r[:lock_file]}` absent: this repo carries no GS v1 lock |"
    ]
  else
    append(
      ["| generator | ✅ | `#{generator_of(r[:lock])}` |"],
      map(
        fn(row)
          "| lock `#{row[:backend]}` | #{mark(row[:spec] == path_basename(snapshot_of(r[:sha])) or r[:sha].nil?)} | spec `#{row[:spec]}` blake3 `#{row[:blake3]}` output `#{row[:output]}` |"
        end,
        rows
      )
    )
  end
end

@doc """
source_line: Where the spec came from, as a row of the receipt. An overlay is red until the source holds the snapshot.
"""
def source_line(r)
  if r[:source] == "overlay"
    "| spec source | ❌ | `#{r[:source_input]}` does not hold `#{snapshot_of(r[:sha])}`: generated against an overlay of it, and gate spec-source stays red until the source carries this snapshot |"
  elsif r[:source] == "locked" and (r[:sha].nil? or r[:sha] == "")
    "| spec source | ➖ | no spec-sha given: regenerated at the spec `#{r[:source_input]}` locks |"
  elsif r[:source] == "locked"
    "| spec source | ✅ | `#{r[:source_input]}` holds `#{snapshot_of(r[:sha])}` at its locked revision |"
  else
    "| spec source | ➖ | spec fetched directly from `#{r[:spec_repo]}` |"
  end
end

@doc """
passed_word: A gate's result as a word.

    passed_word(true) #=> "passed"
"""
def passed_word(ok)
  if ok
    "passed"
  else
    "failed"
  end
end

@doc """
release_mark: The mark for a release that is named or not.

    release_mark(nil) #=> "➖"
"""
def release_mark(release)
  if release.nil? or release == ""
    "➖"
  else
    "✅"
  end
end

@doc """
gate_refs: every gate a regeneration must pass on a system: each flake check, the default package when there is one, then each extra ref.

    gate_refs("x86_64-linux", ["generation"], ["default"], [])[1] #=> {name: "packages.default", ref: ".#packages.x86_64-linux.default"}
    gate_refs("s", [], [], [".#a"]) #=> [{name: ".#a", ref: ".#a"}]
"""
def gate_refs(system, checks, packages, extra)
  append(
    map(
      (c) -> {name: "checks.#{c}", ref: ".#checks.#{system}.#{c}"},
      checks or []
    ),
    if member?("default", packages or [])
      [{name: "packages.default", ref: ".#packages.#{system}.default"}]
    else
      []
    end,
    map((e) -> {name: e, ref: e}, extra or [])
  )
end

@doc """
failed_gate: the first gate that is red: a stage that could not run, a spec source without the snapshot, no gate at all (a repository with nothing to verify a regeneration is never green), or the first gate that failed; nil when every gate is green.

    failed_gate(nil, "locked", [{name: "a", ok: true}, {name: "b", ok: false}]) #=> "b"
    failed_gate(nil, "overlay", [{name: "a", ok: true}]) #=> "spec-source"
    failed_gate("generate", "overlay", []) #=> "generate"
    failed_gate(nil, "locked", [{name: "a", ok: true}]) #=> nil
    failed_gate(nil, "none", []) #=> "no-gates"
"""
def failed_gate(stage, source, gates)
  red = filter((g) -> not g[:ok], gates)
  if stage != nil
    stage
  elsif source == "overlay"
    "spec-source"
  elsif gates == []
    "no-gates"
  elsif red != []
    first(red)[:name]
  end
end

@doc """
outcome_of: what a regeneration did: red when a gate failed, unchanged when nothing changed, else landed.

    outcome_of(true, "generate") #=> "red"
    outcome_of(false, nil) #=> "unchanged"
    outcome_of(true, nil) #=> "landed"
"""
def outcome_of(changed, failed)
  if failed != nil
    "red"
  elsif not changed
    "unchanged"
  else
    "landed"
  end
end

@doc """
receipt_of: the regeneration receipt as text: spec revision, release, spec source, the GS v1 lock and each gate with its verdict. It is the commit body on green and the run summary always.

    contains?(receipt_of({sha: "abc", release: "v1", source: "none", spec_repo: "o/r", lock: nil, lock_file: "iac-forge.lock", gates: [], failed: nil, run_url: "u"}), "Spec: abc") #=> true
"""
def receipt_of(r)
  gates = map(
    (g) -> "| gate `#{g[:name]}` | #{mark(g[:ok])} | #{passed_word(g[:ok])} |",
    r[:gates]
  )
  verdict = if r[:failed].nil?
    "every gate green"
  else
    "red at gate #{r[:failed]}"
  end
  join(
    append(
      [
        "| | | |",
        "|---|---|---|",
        "| spec | ✅ | `#{r[:spec_repo]}@#{r[:sha] or "head"}` |",
        "| release | #{release_mark(r[:release])} | `#{r[:release] or "none"}` |",
        source_line(r)
      ],
      lock_lines(r),
      gates,
      [
        "",
        "Verdict: #{verdict}",
        "Spec: #{r[:sha] or "head"}",
        "Run: #{r[:run_url]}"
      ]
    ),
    unlines([""])
  )
end

@doc """
tail_of: the last 2000 characters of a step's output, the part that names its failure.

    tail_of("short") #=> "short"
"""
def tail_of(text)
  t = to_s(text)
  n = length(t)
  if n <= 2000
    t
  else
    moji::slice_chars(t, n - 2000, 2000)
  end
end

@doc """
gate_doc: one gate as the receipt carries it: its name, its verdict, and on red what the build said.

    gate_doc({name: "g", ok: false, detail: "hash mismatch"})["detail"] #=> "hash mismatch"
"""
def gate_doc(g)
  base = {"name" => g[:name], "ok" => g[:ok]}
  if g[:ok]
    base
  else
    assoc(base, "detail", g[:detail] or "")
  end
end

@doc """
replaced: a text with every [from, to] pair applied in order, each from replaced everywhere it occurs.

    replaced("a=sha256-old;", [["sha256-old", "sha256-new"]]) #=> "a=sha256-new;"
"""
def replaced(text, pairs)
  reduce((t, p) -> replace(t, p[0], p[1]), text, pairs or [])
end

@doc """
pairs_of: the [from, to] replacements a JSON input names, as a list of string pairs or as an object from each from to its to (blue writes a list of pairs as an object), or a refusal when it is neither.

    pairs_of("[[\"a\",\"b\"]]")[:pairs] #=> [["a", "b"]]
    pairs_of("")[:pairs] #=> []
"""
def pairs_of(text)
  read = if text.nil? or trim(text) == ""
    []
  else
    json_read(text) rescue nil
  end
  doc = if map?(read)
    map_entries(read)
  else
    read
  end
  if list?(doc) and
      every?(
        fn(p)
          list?(p) and
            length(p) == 2 and
            string?(p[0]) and
            string?(p[1]) and
            p[0] != ""
        end,
        doc
      )
    {pairs: doc, refused: nil}
  else
    {
      pairs: [],
      refused: "factory-regen: replacements must be a JSON array of [from, to] string pairs"
    }
  end
end

@doc """
applied: Makes every replacement in every file that holds its text.
"""
def applied(pairs)
  map(
    fn(p)
      files = koutei::lines_of(
        stdout_of(exec_capture("git", "grep", "-l", "-F", "--", p[0]))
      )
      map((f) -> write_file(f, replaced(read_file(f), [p])), files)
    end,
    pairs
  )
end

@doc """
first_red: run each argv in order until one fails: whether all passed, and the failing command with the tail of what it printed.

    first_red([], (_a) -> {ok: false, stdout: "", stderr: ""})[:ok] #=> true
    first_red([["go", "get", "m"]], (_a) -> {ok: false, stdout: "", stderr: "go: m: unknown revision"})[:detail] #=> "$ go get m\ngo: m: unknown revision"
"""
def first_red(argvs, runner)
  reduce(
    fn(acc, argv)
      if not acc[:ok]
        acc
      else
        out = runner(argv)
        if out[:ok]
          acc
        else
          {
            ok: false,
            detail: tail_of(
              join(
                filter(
                  (x) -> trim(x) != "",
                  ["$ #{join(argv, " ")}", out[:stdout], out[:stderr]]
                ),
                line_break
              )
            )
          }
        end
      end
    end,
    {ok: true, detail: nil},
    argvs
  )
end

@doc """
receipt_doc: the machine-readable receipt the run uploads: what the judge's WorkOrder names on red.

    receipt_doc({sha: "abc", release: "v1", source: "locked", lock: nil, gates: [{name: "g", ok: false}], failed: "g", run_url: "u"}, "o/r", "red", nil)["failed_gate"] #=> "g"
"""
def receipt_doc(r, repo, outcome, commit)
  {
    "repo" => repo,
    "spec_sha" => r[:sha] or "",
    "release" => r[:release] or "",
    "source" => r[:source],
    "generator" => generator_of(r[:lock]),
    "lock" => map(
      fn(row)
        {
          "backend" => row[:backend],
          "spec" => row[:spec],
          "blake3" => row[:blake3],
          "output" => row[:output]
        }
      end,
      lock_rows(r[:lock])
    ),
    "gates" => map(gate_doc, r[:gates]),
    "failed_gate" => r[:failed],
    "detail" => r[:detail],
    "seams" => r[:seams] or [],
    "outcome" => outcome,
    "commit" => commit,
    "run_url" => r[:run_url]
  }
end

@doc """
shown: Prints a text, ending it with a line break when it has none.
"""
def shown(text)
  if text != nil and text != ""
    write_stdout(text)
    if not ends_with?(text, unlines([""]))
      write_stdout(unlines([""]))
    end
  end
end

@doc """
run: Runs a command and answers with all it said. A command that cannot start answers 127.
"""
def run(argv)
  write_stdout(unlines(["factory-regen: #{join(argv, " ")}"]))
  cap = exec_capture(*argv) rescue nil
  if cap.nil?
    {ok: false, stdout: "", stderr: "cannot start #{first(argv)}", status: 127}
  else
    shown(stderr_of(cap))
    {
      ok: status_of(cap) == 0,
      stdout: stdout_of(cap),
      stderr: stderr_of(cap),
      status: status_of(cap)
    }
  end
end

@doc """
must: What a command printed. It fails the run when the command does.
"""
def must(argv, why)
  r = run(argv)
  if not r[:ok]
    fail("factory-regen: #{why} (#{first(argv)} exited #{r[:status]})")
  end
  r[:stdout]
end

@doc """
fetch_spec: Downloads the spec at one commit into a directory.
"""
def fetch_spec(repo, sha, dir)
  url = spec_url(repo, sha)
  answer = http_request(
    "GET",
    url,
    [%w[User-Agent factory-regen], %w[Accept application/vnd.github.raw]],
    "",
    120_000
  )
  if answer[:status] != 200
    fail("factory-regen: #{url} answered #{answer[:status]}")
  end
  file = path_join(dir, "openapi-#{short(sha)}.yaml")
  write_file(file, answer[:body])
  {file:, text: answer[:body]}
end

@doc """
spec_named_in: the spec revision a regeneration commit message names on its Spec line, or nil.

    spec_named_in("regen: spec abc\n\nSpec: 70bb89258ac47d31\nRun: x") #=> "70bb89258ac47d31"
    spec_named_in("chore: nothing") #=> nil
"""
def spec_named_in(message)
  line = first(
    filter(
      (l) -> starts_with?(l, "Spec: "),
      split(to_s(message or ""), line_break)
    )
  )
  if line != nil
    named = trim(after_first(line, "Spec: "))
    if named != ""
      named
    end
  end
end

@doc """
carry_argv: the eco call that carries every removed API element of the previous spec into the new one as a deprecated no-op and records it in the ledger.

    carry_argv("github:pleme-io/eco/r", {old: "/o.yaml", new: "/n.yaml", ledger: "/l.json", release: "v2", since: "2026-12-10", out: "/c.yaml", sha: "s"})[4] #=> "carry"
"""
def carry_argv(eco, c)
  [
    "nix",
    "run",
    "#{eco}#eco",
    "--",
    "carry",
    "--old",
    c[:old],
    "--new",
    c[:new],
    "--ledger",
    c[:ledger],
    "--release",
    c[:release],
    "--since",
    c[:since],
    "--out",
    c[:out],
    "--spec-sha",
    c[:sha]
  ]
end

@doc """
eco_ref: The flake that holds the generator.
"""
def eco_ref()
  input_or("eco", ECO)
end

@doc """
carried_spec: The spec with the elements it dropped kept as deprecated, and the ledger of them.
"""
def carried_spec(spec, spec_repo, sha, release, dir)
  work = path_join(dir, "deprecations.json")
  if is_file?("deprecations.json")
    write_file(work, read_file("deprecations.json"))
  end
  ledger = if is_file?(work)
    json_read(read_file(work)) rescue nil
  end
  head = trim((run(%w[git log -1 --format=%B]) or {})[:stdout] or "")
  previous = (ledger or {})["spec"] or spec_named_in(head)
  old = if previous.nil? or previous == sha
    spec
  else
    fetch_spec(spec_repo, previous, dir)
  end
  out = path_join(dir, "carried-#{short(sha)}.yaml")
  since = trim(must(%w[date -u +%F], "cannot read the date"))
  must(
    carry_argv(
      eco_ref,
      {
        old: old[:file],
        new: spec[:file],
        ledger: work,
        release: release or short(sha),
        since:,
        out:,
        sha:
      }
    ),
    "cannot carry the removed API elements forward"
  )
  {file: out, text: read_file(out), ledger: work}
end

@doc """
recorded_deprecations: Writes the ledger of deprecated elements and its page into the repository.
"""
def recorded_deprecations(ledger)
  if ledger != nil and is_file?(ledger)
    write_file("deprecations.json", read_file(ledger))
    write_file(
      "DEPRECATIONS.md",
      must(
        [
          "nix",
          "run",
          "#{eco_ref}#eco",
          "--",
          "deprecations",
          "--ledger",
          "deprecations.json"
        ],
        "cannot render the deprecation ledger"
      )
    )
  end
end

@doc """
input_path: Where a locked input is in the store.
"""
def input_path(name)
  trim(
    must(
      [
        "env",
        "FACTORY_REGEN_LOCK=#{path_join(getenv("PWD", "."), "flake.lock")}",
        "FACTORY_REGEN_INPUT=#{name}",
        "nix",
        "eval",
        "--impure",
        "--raw",
        "--file",
        path_join(getenv("GITHUB_ACTION_PATH", "."), "input-path.nix")
      ],
      "flake.lock locks no input #{name}"
    )
  )
end

@doc """
overlay: The source with the wanted spec in place. The locked source serves when it holds that spec already; otherwise a copy carries it.
"""
def overlay(src, sha, spec_text, dir)
  manifest = read_file(path_join(src, "forge-gen.toml")) rescue nil
  current = spec_path_in(manifest)
  wanted = snapshot_of(sha)
  if current.nil?
    fail("factory-regen: #{src}/forge-gen.toml names no spec.path")
  end
  if current == wanted
    {source: "locked", override: []}
  else
    target = path_join(dir, "spec-source")
    must(["cp", "-R", src, target], "cannot copy the spec source")
    must(["chmod", "-R", "u+w", target], "cannot make the overlay writable")
    write_file(path_join(target, wanted), spec_text)
    write_file(
      path_join(target, "forge-gen.toml"),
      retarget(manifest, current, wanted)
    )
    {
      source: "overlay",
      override: ["--override-input", input("source-input"), "path:#{target}"]
    }
  end
end

@doc """
seam_paths: the consumer-owned paths a regeneration must leave as they are, without blanks or duplicates.

    seam_paths(["src/auth.rs", "", "flake.nix", "src/auth.rs"]) #=> ["src/auth.rs", "flake.nix"]
"""
def seam_paths(lines)
  reduce(
    fn(acc, l)
      p = trim(l)
      if p == "" or member?(p, acc)
        acc
      else
        append(acc, [p])
      end
    end,
    [],
    lines or []
  )
end

@doc """
kept_seams?: restore every seam to HEAD (a path HEAD lacks is removed) in the work tree at dir, and whether they are then byte-identical to HEAD.

    kept_seams?("/no/such/dir", []) #=> true
"""
def kept_seams?(dir, lines)
  paths = seam_paths(lines)
  if paths == []
    true
  else
    map(
      fn(p)
        restored = get(
          run(
            [
              "git",
              "-C",
              dir,
              "restore",
              "--source=HEAD",
              "--staged",
              "--worktree",
              "--",
              p
            ]
          ),
          :ok
        )
        if not restored
          run(["git", "-C", dir, "clean", "-fdq", "--", p])
        end
      end,
      paths
    )
    trim(
      stdout_of(
        exec_capture("git", "-C", dir, "status", "--porcelain", "--", *paths)
      )
    ) == ""
  end
end

@doc """
patch_applied?: whether a unified diff applies to the work tree at dir; the diff is written to file and applied with git apply.

    patch_applied?("/no/such/dir", "not a diff", "/no/such/dir/p") #=> false
"""
def patch_applied?(dir, patch, file)
  wrote = begin
    write_file(file, patch)
    true
  rescue _e
    false
  end
  wrote and
    get(
      run(
        [
          "git",
          "-C",
          dir,
          "apply",
          "--recount",
          "--ignore-whitespace",
          "--whitespace=nowarn",
          file
        ]
      ),
      :ok
    )
end

@doc """
staged_for_gates?: stage every change in the work tree at dir, so a flake gate (which reads a git tree's tracked files only) sees the files a generator added, not just the ones it changed.

    staged_for_gates?("/no/such/dir") #=> false
"""
def staged_for_gates?(dir)
  run(["git", "-C", dir, "add", "-A"])[:ok]
end

@doc """
gated: Every gate with its result, and the end of its log when it is red.

    gated([]) #=> []
"""
def gated(gates)
  map(
    fn(g)
      r = run(["nix", "build", "--no-link", g[:ref]])
      if r[:ok]
        assoc(g, :ok, true)
      else
        assoc(assoc(g, :ok, false), :detail, tail_of(r[:stderr]))
      end
    end,
    gates
  )
end

@doc """
attr_names: The names under a flake attribute, none when it cannot be read.
"""
def attr_names(ref)
  r = run(["nix", "eval", "--json", ref, "--apply", "builtins.attrNames"])
  if r[:ok]
    json_read(r[:stdout]) rescue []
  else
    []
  end
end

@doc """
pushed: Commits the regeneration and pushes it, rebasing once when the branch moved. It answers with the commit, or nil.
"""
def pushed(branch, message_file, name, email)
  who = ["-c", "user.name=#{name}", "-c", "user.email=#{email}"]
  must(%w[git add -A], "cannot stage the regeneration")
  must(
    append(["git"], who, ["commit", "-q", "-F", message_file]),
    "cannot commit the regeneration"
  )
  first_try = run(["git", "push", "origin", "HEAD:#{branch}"])
  ok = if first_try[:ok]
    true
  else
    run(append(["git"], who, ["pull", "--rebase", "origin", branch]))[:ok] and
      run(["git", "push", "origin", "HEAD:#{branch}"])[:ok]
  end
  if ok
    trim(must(%w[git rev-parse HEAD], "cannot read the commit"))
  end
end

@doc """
main: Regenerates the repository from the spec, runs its gates, and pushes only when every one is green. The receipt is written either way.
"""
def main()
  sha = input("spec-sha")
  release = input("release")
  spec_repo = input("spec-repo")
  dir = getenv("RUNNER_TEMP", "/tmp")
  lock_file = input_or("lock-file", "iac-forge.lock")
  source_input = input("source-input")
  fetched = if sha.nil?
    {file: "", text: nil}
  elsif spec_repo.nil?
    fail("factory-regen: spec-repo is required with spec-sha: the spec repository, owner/name")
  else
    fetch_spec(spec_repo, sha, dir)
  end
  spec = if sha != nil and
      source_input.nil? and
      truthy?(input_or("deprecations", "true"))
    carried_spec(fetched, spec_repo, sha, release, dir)
  else
    fetched
  end
  if source_input != nil
    must(
      ["nix", "flake", "update", source_input],
      "cannot update #{source_input}"
    )
  end
  src = if source_input != nil
    input_path(source_input)
  elsif input("source-ref") != nil
    json_at(
      json_read(
        must(
          ["nix", "flake", "prefetch", "--json", input("source-ref")],
          "cannot fetch the source"
        )
      ),
      "storePath"
    )
  end
  laid = if source_input != nil and sha != nil
    overlay(src, sha, spec[:text], dir)
  elsif source_input != nil
    {source: "locked", override: []}
  else
    {source: "none", override: []}
  end
  ctx = {
    "@SPEC_SHA@" => sha,
    "@RELEASE@" => release,
    "@SPEC_FILE@" => spec[:file],
    "@SOURCE@" => src
  }
  generate = input("generate")
  gen_run = if generate.nil?
    {ok: true, detail: nil}
  else
    first_red([append(%w[nix run], laid[:override], [".##{generate}"])], run)
  end
  generated = gen_run[:ok]
  cmds = commands_of(input("commands"), ctx)
  if cmds[:refused] != nil
    fail(cmds[:refused])
  end
  cmd_run = if generated
    first_red(cmds[:argvs], run)
  else
    {ok: false, detail: nil}
  end
  commanded = generated and cmd_run[:ok]
  swaps = pairs_of(input("replacements"))
  if swaps[:refused] != nil
    fail(swaps[:refused])
  end
  if commanded
    applied(swaps[:pairs])
  end
  if commanded
    recorded_deprecations(
      spec[:ledger] or
        if src != nil and is_file?(path_join(src, "deprecations.json"))
          path_join(src, "deprecations.json")
        end
    )
  end
  patch = input("patch")
  patched = if commanded and patch != nil
    patch_applied?(".", patch, path_join(dir, "factory-regen.patch"))
  else
    true
  end
  seams = input_lines("seams")
  kept = commanded and patched and kept_seams?(".", seams)
  stage = if not generated
    "generate"
  elsif not commanded
    "commands"
  elsif not patched
    "patch"
  elsif not kept
    "seams"
  end
  stage_detail = if stage == "generate"
    gen_run[:detail]
  elsif stage == "commands"
    cmd_run[:detail]
  elsif stage == "patch"
    "the proposed patch did not apply to the regenerated tree"
  elsif stage == "seams"
    "a consumer-owned path changed after the seams were restored"
  end
  if stage.nil?
    staged_for_gates?(".")
  end
  system = trim(
    must(
      %w[nix eval --impure --raw --expr builtins.currentSystem],
      "cannot read the system"
    )
  )
  gates = if stage.nil? and laid[:source] != "overlay"
    gated(
      gate_refs(
        system,
        attr_names(".#checks.#{system}"),
        attr_names(".#packages.#{system}"),
        input_lines("verify")
      )
    )
  else
    []
  end
  failed = failed_gate(stage, laid[:source], gates)
  changed = trim(
    must(%w[git status --porcelain], "cannot read the work tree")
  ) != ""
  lock = if is_file?(lock_file)
    json_read(read_file(lock_file)) rescue nil
  end
  r = {
    sha:,
    release:,
    spec_repo:,
    source: laid[:source],
    source_input:,
    lock:,
    lock_file:,
    gates:,
    failed:,
    seams: seam_paths(seams),
    detail: stage_detail,
    run_url: "#{getenv("GITHUB_SERVER_URL", "https://github.com")}/#{getenv("GITHUB_REPOSITORY", "")}/actions/runs/#{getenv("GITHUB_RUN_ID", "")}"
  }
  outcome = outcome_of(changed, failed)
  message_file = path_join(dir, "factory-regen-commit.txt")
  write_file(
    message_file,
    join([title_of(r), "", receipt_of(r)], unlines([""]))
  )
  commit = if outcome == "landed" and truthy?(input_or("push", "true"))
    pushed(
      input_or("branch", getenv("GITHUB_REF_NAME", "main")),
      message_file,
      input_or("author-name", "github-actions[bot]"),
      input_or(
        "author-email",
        "41898282+github-actions[bot]@users.noreply.github.com"
      )
    )
  end
  final = if outcome == "landed" and
      truthy?(input_or("push", "true")) and
      commit.nil?
    assoc(r, :failed, "push")
  else
    r
  end
  final_outcome = outcome_of(changed, final[:failed])
  receipt_path = path_join(dir, "factory-regen-receipt.json")
  write_file(
    receipt_path,
    json_stringify(
      receipt_doc(final, getenv("GITHUB_REPOSITORY", ""), final_outcome, commit)
    )
  )
  output("outcome", final_outcome)
  output("failed-gate", final[:failed] or "")
  output("commit", commit or "")
  output("receipt-path", receipt_path)
  output("changed", changed)
  output("source", laid[:source])
  output("spec-short", short(sha))
  summary(
    join(
      ["### Factory regeneration: #{final_outcome}", "", receipt_of(final)],
      unlines([""])
    )
  )
  if final[:failed] != nil
    fail(
      "factory-regen: red at gate #{final[:failed]} for spec #{short(sha)}; nothing pushed"
    )
  end
end

test "a spec revision names its snapshot and its branch by its first twelve characters"
  assert short("b7900829ed2e133cecba47fb5bc5a4226f8d5695") == "b7900829ed2e"
  assert snapshot_of("ed7443b558bf00") == "specs/ed7443b558bf.yaml"
end

test "the spec path is read from the spec table only"
  text = unlines(
    [
      "# comment",
      "[spec]",
      "path = \"specs/ed7443b558bf.yaml\"",
      "",
      "[iac]",
      "resources = \"resources/\""
    ]
  )
  assert spec_path_in(text) == "specs/ed7443b558bf.yaml"
  assert spec_path_in(
    unlines(["[output]", "path = \"x\"", "[spec]", "path = \"y\""])
  ) == "y"
  assert spec_path_in(nil).nil?
end

test "retarget moves only the quoted spec path and refuses when it is absent"
  text = unlines(
    ["[spec]", "path = \"specs/a.yaml\"", "[docs]", "x = \"specs/a.yaml.bak\""]
  )
  moved = retarget(text, "specs/a.yaml", "specs/b.yaml")
  assert spec_path_in(moved) == "specs/b.yaml"
  assert contains?(moved, "specs/a.yaml.bak")
  assert retarget(text, "specs/z.yaml", "specs/b.yaml").nil?
end

test "commands fill every placeholder, refuse a shell and refuse a malformed list"
  ctx = {
    "@SPEC_SHA@" => "abc",
    "@RELEASE@" => "v1",
    "@SPEC_FILE@" => "/t/s.yaml",
    "@SOURCE@" => "/s"
  }
  got = commands_of(
    "[[\"nix\",\"run\",\"x\",\"--\",\"--spec\",\"@SPEC_FILE@\",\"--resources\",\"@SOURCE@/resources\"],[\"go\",\"get\",\"m@@SPEC_SHA@\"]]",
    ctx
  )
  assert got[:refused].nil?
  assert got[:argvs] ==
    [
      %w[nix run x -- --spec /t/s.yaml --resources /s/resources],
      %w[go get m@abc]
    ]
  assert commands_of("[[\"/bin/sh\",\"-c\",\"x\"]]", ctx)[:refused] != nil
  assert commands_of("{\"a\":1}", ctx)[:refused] != nil
  assert commands_of("[[]]", ctx)[:refused] != nil
  assert commands_of("not json", ctx)[:refused] != nil
  assert commands_of(nil, ctx)[:argvs] == []
  assert placeheld("@RELEASE@", {}) == ""
end

test "the receipt names the generator, each lock row and each gate, and an absent lock says so"
  lock = {
    "generator" => {"name" => "iac-forge", "version" => "0.2.5"},
    "rows" => [
      {
        "backend" => "crossplane",
        "spec" => {"name" => "b7900829ed2e.yaml", "blake3" => "bb"},
        "ir" => "i",
        "output" => "oo"
      }
    ]
  }
  r = {
    sha: "b7900829ed2e133c",
    release: "v5.0.42",
    spec_repo: "example-org/example-api",
    source: "locked",
    source_input: "example-spec-source",
    lock:,
    lock_file: "iac-forge.lock",
    gates: [
      {name: "checks.generation", ok: true},
      {name: "packages.default", ok: false}
    ],
    failed: "packages.default",
    run_url: "u"
  }
  text = receipt_of(r)
  assert contains?(text, "`iac-forge@0.2.5`")
  assert contains?(
    text,
    "| lock `crossplane` | ✅ | spec `b7900829ed2e.yaml` blake3 `bb` output `oo` |"
  )
  assert contains?(text, "| gate `packages.default` | ❌ | failed |")
  assert contains?(text, "Verdict: red at gate packages.default")
  assert contains?(text, "Spec: b7900829ed2e133c")
  assert contains?(
    receipt_of(assoc(r, :source, "overlay")),
    "gate spec-source stays red"
  )
  stale = receipt_of(
    assoc(
      r,
      :lock,
      assoc(
        lock,
        "rows",
        [
          {
            "backend" => "crossplane",
            "spec" => {"name" => "ed7443b558bf.yaml", "blake3" => "x"},
            "output" => "y"
          }
        ]
      )
    )
  )
  assert contains?(stale, "| lock `crossplane` | ❌ |")
  absent = receipt_of(assoc(assoc(r, :lock, nil), :source, "none"))
  assert contains?(absent, "carries no GS v1 lock")
  assert contains?(absent, "spec fetched directly")
  assert title_of(r) == "regen: spec b7900829ed2e (v5.0.42)"
  headless = receipt_of(assoc(r, :sha, nil))
  assert contains?(headless, "no spec-sha given")
  assert not contains?(headless, "specs/head.yaml")
  doc = receipt_doc(r, "pleme-io/x", "red", nil)
  assert doc["failed_gate"] == "packages.default"
  assert doc["generator"] == "iac-forge@0.2.5"
  assert doc["gates"] ==
    [
      {"name" => "checks.generation", "ok" => true},
      {"name" => "packages.default", "ok" => false, "detail" => ""}
    ]
end

test "every check, the default package and each extra ref is a gate, and the first red one names the verdict"
  gates = gate_refs(
    "x86_64-linux",
    %w[default generation surface],
    %w[crds default],
    [".#extra"]
  )
  assert map((g) -> g[:name], gates) ==
    [
      "checks.default",
      "checks.generation",
      "checks.surface",
      "packages.default",
      ".#extra"
    ]
  assert gates[2][:ref] == ".#checks.x86_64-linux.surface"
  assert gate_refs("s", nil, nil, nil) == []
  assert failed_gate("commands", "locked", [{name: "a", ok: false}]) ==
    "commands"
  assert failed_gate(
    nil,
    "none",
    [{name: "a", ok: false}, {name: "b", ok: false}]
  ) == "a"
  assert outcome_of(false, "a") == "red"
  assert failed_gate(nil, "locked", []) == "no-gates"
  assert outcome_of(true, nil) == "landed"
end

test "a seam stays byte-identical through a regeneration, and an undeclared hand-owned file does not"
  dir = path_join(getenv("TMPDIR", "/tmp"), "factory-regen-seam-test")
  rm_rf(dir)
  mkdir_p(path_join(dir, "src"))
  g = ["git", "-C", dir, "-c", "user.name=t", "-c", "user.email=t@t"]
  run(["git", "init", "-q", dir])
  write_file(path_join(dir, "src/auth.rs"), unlines(["hand-owned hardening"]))
  write_file(path_join(dir, "src/api.rs"), unlines(["generated v1"]))
  run(append(g, %w[add -A]))
  run(append(g, %w[commit -q -m base]))
  write_file(path_join(dir, "src/auth.rs"), unlines(["generator scaffold"]))
  write_file(path_join(dir, "src/api.rs"), unlines(["generated v2"]))
  write_file(path_join(dir, "module.nix"), unlines(["generator extra"]))
  assert kept_seams?(dir, ["src/api.rs"])
  assert read_file(path_join(dir, "src/auth.rs")) ==
    unlines(["generator scaffold"])
  assert kept_seams?(dir, %w[src/auth.rs module.nix])
  assert read_file(path_join(dir, "src/auth.rs")) ==
    unlines(["hand-owned hardening"])
  assert not is_file?(path_join(dir, "module.nix"))
  assert read_file(path_join(dir, "src/api.rs")) == unlines(["generated v1"])
  rm_rf(dir)
end

test "a red gate carries what the build said, and replacements rewrite every occurrence"
  assert get(
    gate_doc(
      {
        name: "packages.default",
        ok: false,
        detail: "specified: sha256-A got: sha256-B"
      }
    ),
    "detail"
  ) == "specified: sha256-A got: sha256-B"
  assert gate_doc({name: "g", ok: true})["detail"].nil?
  assert replaced(
    "npmDepsHash = \"sha256-A\"; x = sha256-A",
    [%w[sha256-A sha256-B]]
  ) == "npmDepsHash = \"sha256-B\"; x = sha256-B"
  assert pairs_of("[[\"x\",1]]")[:refused] != nil
  assert pairs_of("[[\"\",\"b\"]]")[:refused] != nil
  assert pairs_of("[[\"a\",\"b\"],[\"c\",\"d\"]]")[:pairs] == [%w[a b], %w[c d]]
  assert pairs_of(json_stringify([%w[sha256-A sha256-B]]))[:pairs] ==
    [%w[sha256-A sha256-B]]
  assert length(tail_of(join(map((_) -> "x", range(0, 2500)), ""))) == 2000
end

test "a resolver patch applies to the work tree, and one that does not apply is refused"
  dir = path_join(getenv("TMPDIR", "/tmp"), "factory-regen-patch-test")
  rm_rf(dir)
  mkdir_p(dir)
  g = ["git", "-C", dir, "-c", "user.name=t", "-c", "user.email=t@t"]
  run(["git", "init", "-q", dir])
  write_file(path_join(dir, "a.txt"), unlines(%w[one two]))
  run(append(g, %w[add -A]))
  run(append(g, %w[commit -q -m base]))
  good = unlines(
    ["--- a/a.txt", "+++ b/a.txt", "@@ -1,2 +1,2 @@", " one", "-two", "+three"]
  )
  assert patch_applied?(dir, good, path_join(dir, "p1"))
  assert read_file(path_join(dir, "a.txt")) == unlines(%w[one three])
  assert not patch_applied?(dir, good, path_join(dir, "p2"))
  miscounted = unlines(
    ["--- a/a.txt", "+++ b/a.txt", "@@ -1,9 +1,9 @@", " one", "-three", "+four"]
  )
  assert patch_applied?(dir, miscounted, path_join(dir, "p3"))
  assert read_file(path_join(dir, "a.txt")) == unlines(%w[one four])
  rm_rf(dir)
end

test "staging for the gates makes a generator's new file part of the git tree a flake reads"
  dir = path_join(getenv("TMPDIR", "/tmp"), "factory-regen-stage-test")
  rm_rf(dir)
  mkdir_p(dir)
  g = ["git", "-C", dir, "-c", "user.name=t", "-c", "user.email=t@t"]
  run(["git", "init", "-q", dir])
  write_file(path_join(dir, "mod.rs"), unlines(["pub mod a;"]))
  run(append(g, %w[add -A]))
  run(append(g, %w[commit -q -m base]))
  write_file(path_join(dir, "b.rs"), unlines(["new"]))
  assert not contains?(
    stdout_of(exec_capture("git", "-C", dir, "ls-files")),
    "b.rs"
  )
  assert staged_for_gates?(dir)
  assert contains?(
    stdout_of(exec_capture("git", "-C", dir, "ls-files")),
    "b.rs"
  )
  rm_rf(dir)
end

test "a red command puts the command and what it printed on the receipt, so a WorkOrder has evidence"
  ran = first_red(
    [["true"], %w[go get github.com/pleme-io/auth-go@latest], ["never"]],
    fn(argv)
      if argv == ["true"]
        {ok: true, stdout: "", stderr: ""}
      elsif argv == ["never"]
        raise(:refused, "ran past the first red command")
      else
        {
          ok: false,
          stdout: "",
          stderr: "go: github.com/pleme-io/auth-go@latest: replacement directory ../auth-go does not exist"
        }
      end
    end
  )
  assert ran[:ok] == false
  doc = receipt_doc(
    {
      sha: "s",
      release: "r",
      source: "none",
      lock: nil,
      gates: [],
      failed: "commands",
      detail: ran[:detail],
      run_url: "u"
    },
    "o/r",
    "red",
    nil
  )
  assert contains?(doc["detail"], "$ go get github.com/pleme-io/auth-go@latest")
  assert contains?(
    doc["detail"],
    "replacement directory ../auth-go does not exist"
  )
end
