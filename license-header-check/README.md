# pleme-io · license-header-check

> Verify every source file has a typed SPDX-License-Identifier header. Universal — works on any source tree; configurable extensions + license set. Files a caixa manifest pins as upstream (package repository outside pleme-io) are skipped.

**Category**: `security` — 🔒 Security — vuln scans / SBOM / signing / secrets
**Backend**: blue
**Auto-published**: pinnable via `@v0.13.x` tags or floating `@v1` / `@main`

## 30-second quickstart

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: pleme-io/actions/license-header-check@v1
    with:
      exclude-paths: "target node_modules .git vendor dist build"
      extensions: "rs ts js py rb sh"
      license: "MIT"
```

## Inputs

| Name | Required | Default | Description |
|---|---|---|---|
| `blue` | no | `github:pleme-io/blue` | The blue flake blue-setup installs when blue is not on PATH. |
| `exclude-paths` | no | `target node_modules .git vendor dist build` | Space-separated path-prefix excludes |
| `github-token` | no | `` | Passed to blue-setup for private flakes. |
| `extensions` | no | `rs ts js py rb sh` | Space-separated file extensions to check |
| `license` | no | `MIT` | Required SPDX license expression (e.g. MIT, Apache-2.0, MIT OR Apache-2.0) |

## Outputs

| Name | Description |
|---|---|
| `files-scanned` | Files scanned, upstream-pinned files not counted. |
| `missing-count` | Scanned files without the header. |
| `upstream-skipped` | Files a caixa manifest pins as upstream, not scanned. |

## Configuration via `.pleme-io-release.toml`

Per-repo defaults follow 3-tier precedence:
**env var (workflow input) > `.pleme-io-release.toml` > hardcoded default**.

See the [full config schema](https://github.com/pleme-io/substrate/blob/main/lib/release/example-config.toml).

## Architecture

Composite GitHub Action. Logic lives in [`run.b`](./run.b) (blue, tested with
`blue test`); [`action.yml`](./action.yml) runs `blue-setup` when blue is off
PATH, then `blue run run.b`.

Per the ★★ NO-SHELL prime directive
([pleme-io-pattern-core skill](https://github.com/pleme-io/blackmatter-pleme/blob/main/skills/pleme-io-pattern-core/SKILL.md)):
this action's primary logic is typed Lisp, not bash. The substrate's
[`action-shell-lint`](../action-shell-lint/) enforces this fleet-wide on every PR.

## Related primitives — `security` category

[`bandit`](../bandit/) · [`checkov`](../checkov/) · [`conftest`](../conftest/) · [`cosign-verify`](../cosign-verify/) · [`cyclonedx-merge`](../cyclonedx-merge/) · [`gh-secrets-sync`](../gh-secrets-sync/) · [`gosec`](../gosec/) · [`image-scan`](../image-scan/)

## Auto-published on free public CI

Every push to `main` on `pleme-io/actions`:
1. `auto-bump.yml` fires (~10s) → tags `v0.13.{next}`
2. `release.yml` cuts the Docker image (if applicable) + fast-forwards `v1`
3. Consumers using `@v1` see the new revision automatically

**$0/month cost** — GitHub-hosted runners + public-repo free tier.

## License

MIT.

---
*Auto-generated from `action.yml` by [`pleme-doc-gen`](https://github.com/pleme-io/pleme-doc-gen). Do not hand-edit.*
