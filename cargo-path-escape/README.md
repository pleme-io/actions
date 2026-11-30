# pleme-io · cargo-path-escape

> Refuse a tracked Cargo.toml whose `path = "…"` resolves outside the repository. CI checks out one repository, so a sibling-checkout dependency is absent there; each one is annotated at its manifest line.

**Category**: `rust`
**Backend**: blue

## 30-second quickstart

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: pleme-io/actions/cargo-path-escape@main
```

## Inputs

| Name | Required | Default | Description |
|---|---|---|---|
| `blue` | no | `github:pleme-io/blue` | The blue flake blue-setup installs when blue is not on PATH. |
| `github-token` | no | `` | Passed to blue-setup for private flakes. |

## Architecture

Composite GitHub Action. Logic lives in [`run.b`](./run.b) (blue, tested with
`blue test`); [`action.yml`](./action.yml) runs `blue-setup` when blue is off
PATH, then `blue run run.b`.

## License

MIT.
