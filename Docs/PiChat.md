# Chat Agent (Pi)

The Playground embeds a [Pi](https://github.com/earendil-works/pi-mono) chatbot
that can read, edit, validate and simulate Poietic designs through the
[Poietic MCP server](https://github.com/OpenPoiesis/poietic-mcp).

Swift owns the chat UI (`Sources/PoieticPlayground/Panels/ChatPanel.swift`);
Pi remains the agent. The agent runs as a child process of the app:

```text
ChatPanel (ImGui)
  └─ PiRpcClient  (Process + pipes, LF-only JSONL over stdin/stdout)
       └─ pi --mode rpc
            └─ pi-mcp-adapter
                 └─ poietic-mcp  (edits .poietic files in the workspace)
```

## Starting the Pi session

The session starts automatically when the app launches:

1. `Application` creates a `PiAgentController` and, in `run()`, binds it to
   the workspace chat panel and calls `start()`.
2. The controller writes an app-specific MCP config, then spawns:

```bash
node /opt/homebrew/bin/pi \
  --mode rpc \
  --no-builtin-tools \
  --no-context-files \
  --session-dir "$HOME/Library/Application Support/PoieticPlayground/agent/sessions" \
  --mcp-config "$HOME/Library/Application Support/PoieticPlayground/agent/mcp.json"
```

`--no-builtin-tools` keeps the agent focused on the Poietic MCP tools instead
of shell and file editing. Paths are configured in `PiAgentSettings`
(defaults in `Sources/PoieticPlayground/Agent/PiAgentController.swift`).

The session is isolated from your normal Pi setup in two ways:

- **Sessions** are stored under the app's Application Support directory, not
  `~/.pi/agent/sessions`.
- **MCP servers** come from the generated `mcp.json` (pointing at the Poietic
  MCP server with `POIETIC_MCP_WORKSPACE` and `POIETIC_BIN` env vars), not
  from your global `~/.config/mcp/mcp.json`.

Everything else — installed Pi packages, extensions, skills, credentials —
is loaded from your normal `~/.pi/agent` setup. The child process is
terminated when the app quits, and can be restarted from
Settings > Chat Agent (Pi) > "Restart Agent".

## Model connection

By default the agent uses whatever provider and model your Pi installation
uses (from `~/.pi/agent/settings.json`, e.g. `defaultProvider` and
`defaultModel`), including its credentials. If Pi is not authenticated, run
`pi auth` or `pi` once in a terminal first.

To pin a provider or model for the Playground only, use
Settings > Chat Agent (Pi):

- **Provider (optional)** – e.g. `openrouter`, `anthropic`
- **Model (optional)** – a model pattern or ID, e.g. `*sonnet*` or
  `anthropic/claude-sonnet-4-5`; supports the same fuzzy patterns as Pi's
  `--model` option

Both are passed as `--provider` / `--model` flags to the child process.
Leave them empty to follow your Pi defaults. Click **Restart Agent** after
changing paths, provider or model — settings are persisted to
`agent/settings.json` and the MCP config is regenerated on restart.

## File handoff

The Playground holds a design in memory while the agent edits the `.poietic`
file behind its back, so each chat turn uses an explicit protocol:

1. On send, unsaved changes are saved to the design file first.
2. The prompt is sent with the exact design path and an instruction to call
   `poietic_use_design` on that path before any edits.
3. When the agent settles, the app checks the file's modification time.
4. If the file changed, the design is reloaded (chat history is preserved).
   If you also edited the design in memory during the turn, the app reports
   a conflict instead of overwriting either side.

The agent can only edit designs inside the workspace root (default
`~/Documents/poietic-designs`, configurable in Settings).

## Diagnostics

Every RPC event and the child's stderr are logged to
`~/Library/Application Support/PoieticPlayground/agent/logs/` as JSONL, one
file per app session. Sessions are stored next to it under `agent/sessions/`.
