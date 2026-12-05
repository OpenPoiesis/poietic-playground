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

## Prerequisites

The chat runs Pi and the MCP server as child processes, so the machine
needs the whole toolchain installed. Versions listed are the ones the
feature was developed and tested against.

**1. Node.js** (v26 tested, e.g. `brew install node`)

Runs both the Pi CLI and the Poietic MCP server. Default path:
`/opt/homebrew/bin/node`, configurable in Settings.

**2. Pi CLI** (0.84.4 tested)

```bash
npm install -g @earendil-works/pi-coding-agent
```

Installs `/opt/homebrew/bin/pi`. Verify with `pi --version`. Default path
configurable in Settings.

**3. Model access and API keys**

Pi needs a working provider connection before the chat is useful. The
Playground launches Pi with a minimal environment (`HOME`, `PATH`, `LANG`
only), so API keys exported in your shell rc files will **not** reach the
agent. Credentials must live in Pi's own store:

```bash
pi            # start once, log in to your provider (writes ~/.pi/agent/auth.json)
pi auth check --provider openrouter    # should print: ready
```

The Playground uses whatever provider/model your `~/.pi/agent/settings.json`
sets as defaults (e.g. `defaultProvider: openrouter`,
`defaultModel: ...`), or a per-app override from Settings > Chat Agent.
`pi --list-models` shows what is available.

**4. pi-mcp-adapter** (2.27.0 tested)

The Pi package that bridges MCP servers into Pi. Install as a Pi package
(`pi install npm:pi-mcp-adapter`), which places it in `~/.pi/agent/npm` and
adds it to the packages list in `~/.pi/agent/settings.json`. Without it,
the `--mcp-config` flag passed by the app does nothing and the chat has no
Poietic tools.

**5. Poietic MCP server** (built from source)

```bash
git clone https://github.com/OpenPoiesis/poietic-mcp ~/Documents/github/poietic-mcp
cd ~/Documents/github/poietic-mcp && npm install && npm run build
```

Must produce `dist/index.js`. Default path configurable in Settings. The
server shells out to the `poietic` CLI, which is why it also needs:

**6. Poietic CLI** (0.9 tested)

Easiest: download a prebuilt universal binary from the
[poietic-tool releases](https://github.com/OpenPoiesis/poietic-tool/releases)
(release automation builds one per tag) and put it on disk, e.g. as
`~/.swiftpm/bin/poietic`.

Or build from source:

```bash
git clone https://github.com/OpenPoiesis/poietic-tool ~/Documents/github/poietic-tool
cd ~/Documents/github/poietic-tool && swift build -c release
cp .build/release/poietic ~/.swiftpm/bin/poietic
```

Verify with `poietic --version`. Default path configurable in Settings.

**7. Workspace root** (default `~/Documents/poietic-designs`)

Created automatically on agent startup. Every design the agent may edit
must live (or be saved) here; the chat warns if the open design is outside
it.

All executable paths and the workspace root live in Settings > Chat Agent
(Pi) and persist to `~/Library/Application Support/PoieticPlayground/agent/
settings.json`; they take effect after "Restart Agent".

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

## Testing

Prerequisites: see the Prerequisites section above. The agent can
only edit designs inside the workspace root.

Full loop (add, validate, simulate, reload):

1. Launch the app and open a design from inside the workspace root, e.g.
   `~/Documents/poietic-designs/test-capital.poietic`.
2. Open the chat (`Cmd+Shift+C`) and confirm it says `Pi: connected`.
3. Send: *"Add a Stock called inventory with initial value 100, validate,
   and simulate for 10 years."*
4. Expect streaming assistant text, tool rows ending in `[ok]`, the
   status line `Design reloaded from file`, and the new stock on the
   canvas. Verify with `poietic list --design <path> names`.

Smaller checks:

- **Human edits win**: make a manual edit, send another chat prompt, then
  edit manually while the agent is running. The app must report a conflict
  and never overwrite either side silently.
- **Stop and restart**: send `Stop` mid-turn; the turn aborts. `New Chat`
  starts a fresh Pi session without restarting the process.
- **Clean shutdown**: quit the app and confirm no `pi --mode rpc` process
  remains (`pgrep -f "pi --mode rpc"` returns nothing).
- **Workspace boundary**: with the app-bundle template design open, sending
  a prompt must warn that the design is outside the workspace instead of
  sending.
- **File dialog safety**: `Cmd+O` over an empty directory and over a
  directory with a single file must not crash (regression guard for the
  vendored ImGuiFD fixes).
