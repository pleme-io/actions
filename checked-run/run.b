@moduledoc """
checked-run — run a command, and on failure say what the failure MEANS.

The workflow-level twin of `checked-status` in _tlisp-stdlib. A failing `run:`
already fails the job, so the only thing the shell around it ever added is the
explanation, and that is what gets lost when the explanation is a pile of
`echo "::error::…"` lines wrapped in an `if`.

Argv, never a command string: a shell as the program is refused, so there is
no quoting to get wrong and nothing to inject into. The step runs in
`working-directory`, so `cd DIR && tool …` needs no shell either. The child's
stdout and stderr are printed, then `reason` line by line as error annotations
beside them, and the step exits with the child's own code, never flattened to
1. A program that cannot start exits 2.
"""

use("koutei", %i[annotate input input_lines output])

use("shisutemu", %i[status_of stderr_of stdout_of])

@doc """
SHELLS: The shells a checked command may not start.
"""
SHELLS = %w[sh bash zsh dash ksh fish csh tcsh]

@doc """
shell?: whether a program is a shell, by its base name.

    shell?("/bin/bash") #=> true
"""
def shell?(program)
  member?(path_basename(program), SHELLS)
end

@doc """
refusal: why a program is not run, or nil when it may be.
"""
def refusal(program)
  if program.nil?
    "checked-run: program is required"
  elsif shell?(program)
    "checked-run: #{program} is a shell; pass the program itself as argv"
  end
end

@doc """
explained: the error annotations for a finished run: none when it passed,
else the exit line and then each line of the reason.
"""
def explained(program, code, reason_lines)
  if code == 0
    []
  else
    append(["checked-run: #{program} exited #{code}"], reason_lines)
  end
end

@doc """
ran: the child's capture, or nil when it could not start.
"""
def ran(program, args)
  exec_capture(program, *args) rescue nil
end

@doc """
shown: Prints a text, ending it with a line break when it has none.
"""
def shown(text)
  if text != ""
    write_stdout(text)
    if not ends_with?(text, unlines([""]))
      write_stdout(unlines([""]))
    end
  end
end

@doc """
main: Runs the program and exits with its code, explaining the code when the caller gave a reason for it. A program that cannot start exits 2.
"""
def main()
  program = input("program")
  refused = refusal(program)
  if refused != nil
    annotate("error", refused, [])
    exit_with(2)
  end
  cap = ran(program, input_lines("args"))
  if cap.nil?
    annotate("error", "checked-run: could not start '#{program}'", [])
    exit_with(2)
  end
  code = status_of(cap)
  shown(stdout_of(cap))
  shown(stderr_of(cap))
  output("status", code)
  map(
    (l) -> annotate("error", l, []),
    explained(program, code, input_lines("reason"))
  )
  exit_with(code)
end

test "a shell is refused as the program, by base name"
  assert shell?("bash")
  assert shell?("/usr/bin/sh")
  assert not shell?("nix")
  assert not shell?("bashful")
  assert refusal("zsh") != nil
  assert refusal(nil) == "checked-run: program is required"
  assert refusal("nix").nil?
end

test "a pass explains nothing, a failure names the code and then the reason"
  assert explained("nix", 0, ["why"]) == []
  assert explained("nix", 3, []) == ["checked-run: nix exited 3"]
  assert explained("cargo", 101, ["a private git dep", "blocks publish"]) ==
    ["checked-run: cargo exited 101", "a private git dep", "blocks publish"]
end

test "the child's own code comes back, and a program that cannot start is nil"
  assert status_of(ran("false", [])) == 1
  assert status_of(ran("true", [])) == 0
  assert stdout_of(ran("echo", ["a b", "c"])) == unlines(["a b c"])
  assert ran("no-such-program-checked-run", []).nil?
end
