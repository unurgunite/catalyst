# Language server (LSP)

Catalyst can run as a minimal Language Server Protocol server over stdio:

```bash
catalyst --lsp
```

It reuses the normal rule set, config loading (`--config`) and severity
filtering. Protocol messages use JSON-RPC 2.0 with `Content-Length` framing on
stdin/stdout; Catalyst diagnostics go to stderr.

## Supported features

- `initialize` / `initialized` / `shutdown` / `exit`
- `textDocument/didOpen`, `didChange` (full sync), `didClose` — publishes
  `textDocument/publishDiagnostics` for the in-memory document on every change
- `textDocument/hover` — shows the rule ID, severity, confidence, message and
  suggestion for a finding on the hovered line
- `textDocument/codeAction` — offers a `quickfix` for fixable findings only
  after applying the existing AST-span fix and re-parsing the result; no
  action is offered for unfixable findings or rewrites that would not parse.
  When a range contains several fixable findings, an additional combined
  quickfix applies all of them in one edit.

Diagnostics are filtered by the configured minimum severity (`warning` by
default), matching CLI output. Protocol positions use UTF-16 code units, so
characters outside the Basic Multilingual Plane map correctly.

## Editor setup

### Neovim (>= 0.5, built-in `vim.lsp`)

```lua
vim.lsp.start({
  name = "catalyst",
  cmd = { "/path/to/catalyst", "--lsp" },
  root_dir = vim.fs.dirname(vim.fs.find({".git", "shard.yml"}, { upward = true })[1]),
})
```

### VS Code

VS Code does not ship a generic Crystal LSP client, so use a minimal client
extension (or `vscode-languageclient`) that spawns `catalyst --lsp` as a
stdio server for `crystal` files. The server only needs the standard LSP
`initialize` handshake; there is no custom configuration.

## Smoke test (no GUI)

`spec/catalyst/lsp/server_spec.cr` drives the server over in-memory
`Content-Length` frames and covers `initialize`, `didOpen`, diagnostics,
`hover`, `codeAction`, `didChange`/`didClose`, `shutdown`/`exit`:

```bash
crystal spec spec/catalyst/lsp/server_spec.cr
```

A raw stdin check:

```bash
printf 'Content-Length: 52\r\n\r\n{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
  | catalyst --lsp
```

## Known limits

- Document sync is full-text (`change: 1`); incremental range edits are not
  supported.
- Code actions replace the whole document with the single-finding rewrite;
  multi-finding edits are left to `catalyst --fix`.
- The server does not implement diagnostics pull, formatting, completion or
  workspace-wide project mode (`--project` is not wired into LSP yet).
