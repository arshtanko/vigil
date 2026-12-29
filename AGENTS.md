# Vigil: instructions for an agent

Vigil is a full-screen display that replaces the screensaver. It shows what the person's agents are doing: Claude Code and any others. Hovering shows the name; clicking opens the chat.

You were most likely asked to do one of two things: **make a visual** (what it looks like) or **write an adapter** (where to get the agents). You don't need to change the app's code for this.

The `vigil` command is `~/Library/Application Support/Vigil/vigil` (the app creates it on launch), and in the source code it is `./vigil`. The same steps, in order, are described in the skills: `skills/vigil-visual` and `skills/vigil-connect`.

## Visual

```bash
vigil new visual my-visual        # creates a folder in ~/Library/Application Support/Vigil/visuals/
vigil preview my-visual           # opens in the browser with fake agents
vigil shot my-visual --out a.png --agents 40
vigil check my-visual             # required at the end
vigil demo --visual my-visual --check --out a.mp4   # the whole life of the agents in a little over a minute, plus a video
```

A visual is a folder: `visual.json`, `index.html`, and any files next to them. There is no build step. It appears in the app's menu automatically. `id` matches the folder name.

### Shortcut: the graph is ready, you draw the look

`vigil.graph(canvas, make, { dpr })` lays out the tree, moves the camera, smoothly changes states, and responds to the mouse. You provide `draw(ctx, G, scene)`, which is called every frame. The template from `vigil new visual` is built exactly this way.

`G.W`, `G.H` — size in points, `G.dpr` — pixels per point, `G.t` — time in seconds, `G.cam.z` — camera zoom, `G.near` — 0–1: how close the camera is, for showing detail, `G.o` — the visual's settings plus `G.o.fade`, the same as `vigil.fadeSeconds`.

`scene.A` — the agents; each one has:

| field | what it is |
|---|---|
| `sx, sy, rs` | center and radius on screen |
| `parent`, `kids`, `depth`, `s.sub` | tree; `s.sub` — how many agents are in the branch, including itself |
| `qx, qy` | curve of the link: `quadraticCurveTo(qx, qy, sx, sy)` from `parent.sx, parent.sy` |
| `st` | `queue think tool wait ask err done dark gone` |
| `heat` | brightness 0–1, decreases on its own while a finished agent fades |
| `act hollow ask err done queue` | smooth transition into the state, 0–1 |
| `askE` | 0–1: the path to whoever is waiting for the person passes through the agent |
| `hl`, `flash`, `grow`, `dis` | under the cursor, event flash, appearing, disappearing |
| `fork` | forked chat: `parent` here is the chat it was forked from, but it is not a subagent. Draw the link noticeably differently from subagent links, in the spirit of your visual: in "Porcelain" it is a row of beads, in "Nodes" a glass neck, in "Garden" a strawberry runner. For dots there is `L.dots(a, step)` from `make({ L })` |
| `t` | seconds in the current state; for `done` — since `endedAt` |
| `sd` | the agent's own constant random number: vary shape and phase with it, not with `Math.random()` |
| `root.lum` | brightness of the whole tree: drops to 0.5 while the person points at another one. Multiply by it |
| `hub`, `name`, `agent` | `hub` — the project root, not an agent: it groups the project's chats. Draw it differently from agents and without state colors (its `st` is only `wait` while someone is working, then `dark`): in "Nodes" a ball of its own color, in "Porcelain" a blue one, in "Garden" a stump. It has no `agent`; `agent` — the agent's data, see below |

`scene.pulses` — signals along the links: `{ a, dir, kind, p }`, `p` from 0 to 1, `dir` 1 — toward agent `a`, −1 — from it toward the parent.

### WebGL: the render kit

2D canvas is enough for most visuals. The built-in ones draw with WebGL2 through a small kit from `sdk/graph.js`: `make({ L, gl, settings })`, `const K = gl()` (`null` if there is no WebGL2). The result goes to the screen with `ctx.drawImage(K.cv, 0, 0, G.W, G.H)`. Shortest example — `visuals/porcelain/paint.js`.

- `K.size(w, h)` — call in `resize(G)`, in pixels: `G.W * G.dpr`. `G.px` (one pixel in points) is not computed for you: set `G.px = 1 / G.dpr` there too if you use it.
- `K.prog(vs, fs)` → `use({ name: value })`. `vs = null` — full screen, with `in vec2 uv`. Don't write `#version` or `precision`: the header adds them, along with noise: `h11 h12 h13 h22 h33` (hashes), `n2 n3` (smooth noise), `fbm2`. A number goes in as `float`, or as `int` if the uniform's name starts with `i`; an array of 2–4 numbers — as a vector, `Float32Array` — as `vec4[]`.
- `K.batch(n)` → `draw(array)` — instances: `n` `vec4` each, at `layout(location = 0…n-1)`, four vertices as a strip. Draw all agents in one call.
- `K.blend()` — transparency with **premultiplied alpha**: output `vec4(color * a, a)`, or squares will glow around soft shapes. `vec4(color, 0)` adds light.
- `K.target(w, h)` — an offscreen texture `{ t, f, w, h, free() }`, `RGBA16F` where supported. `K.into(target)` draws into it, `K.into(null)` — to the screen, `K.full()` — a full-screen pass. Call `free()` on the old one in `resize`.
- `K.begin()` … `K.end({ res, t, bloom, haze, expo, vig })` — optional: an HDR scene with glow and a tone curve.

### A visual from scratch

```html
<script src="/sdk/vigil.js"></script>
<script>
  vigil.start({
    agents(list, change) { },     // immediately and on every change; change = { added, changed, removed } — lists of ids
    hit(x, y) { return null },    // who is under the cursor: id or { id, x, y, r }, where it is drawn
    hover(id) { },                // highlight it; null — remove the highlight. Optional
  });
</script>
```

The SDK draws the name label, the cursor, and the jump to the chat; `hit` is enough for it. Don't draw your own label.

Agent: `id`, `parent`, `fork` (which chat it was forked from), `children`, `depth`, `name`, `state`, `detail` (what it is doing), `project`, `source` (whose it is), `startedAt`, `endedAt` (Unix seconds), `alive`, `canOpen`. The list is already in tree-traversal order.

There is also `vigil.settings` (values from `visual.json` and the person's settings), `vigil.fadeSeconds` (how long a finished agent takes to fade) and `vigil.get(id)`. Label colors: the CSS variables `--vigil-paper` and `--vigil-ink` on `:root`.

The app speaks the system language. If you draw your own text, check `vigil.language` (`ru`, `en`, `de`…); without text is even better.

### States

| `state` | `st` in the graph | meaning |
|---|---|---|
| `queued` | `queue` | created, not started yet |
| `thinking` | `think` | the model is thinking |
| `working` | `tool` | running a tool |
| `waiting` | `wait` | waiting for its subagents or a background command |
| `asking` | `ask` | **is waiting for the person** |
| `error` | `err` | stopped because of an error |
| `done` | `done`, then `dark` | finished: fades, then disappears or lights up again |

### Rules

1. **From one agent to a thousand.** Today there are five, tomorrow fifteen hundred. Draw small ones more simply, not just smaller.
2. **`asking` must be visible first**, even from the other end of the room. It is the only state that requires the person.
3. **Color and shape mean the state.** Don't color by project: that conflicts with the states.
4. **Motion is only about events.** If every agent moves, a hundred of them become noise. But do show the event itself: the agent turns from one look into another, rather than being swapped out in a single frame.
5. **Finished agents don't vanish at once:** they fade based on `endedAt`, and if they start again, they light up.
6. **Agents don't jump.** A new one must not shift the others with a jerk.
7. **No network.** Put fonts, images and libraries in the visual's folder. External addresses are blocked so chat names never leave the machine.
8. **The screen stays open for hours.** Keep each frame under 33 ms, with no leaks, and respect `prefers-reduced-motion`.

### Done when

- `vigil check` passes without errors. It opens the visual with 0, 1, 40 and 1500 agents, catches errors and network requests, and checks `hit` and frame duration.
- You have looked at the screenshots with 1, 40 and 1500 agents yourself: `check` cannot tell whether it looks good.
- `vigil demo --visual … --check` passes, and the video shows agents appearing, fading and lighting up again.
- In the 40-agent screenshot, it is easy to find who is waiting for the person, who is working, and who has finished.

## Adapter

```bash
vigil new adapter my-agent        # folder in ~/Library/Application Support/Vigil/adapters/
vigil check my-agent              # runs it for 5 seconds, checks the format, shows the tree
vigil agents                      # what the screen will show
```

An adapter is a program in any language. `adapter.json` says how to run it: `{ "id", "name", "command": ["./adapter.py"] }`. The program prints JSON lines to stdout. Each line is the **complete** list of agents at that moment; any agent not in the list is gone.

```json
{"agents":[{"id":"42","name":"Database migration","state":"working","detail":"Bash: npm test","project":"atlas","startedAt":1798530000}]}
```

| field | |
|---|---|
| `id` | required; does not change while the agent is alive. Give your own ids as they are, in `parent` and `fork` too: Vigil adds the `<adapter>:` prefix itself |
| `name` | required; short name of the chat or task |
| `state` | required; one of the seven states above |
| `parent` | `id` of whoever started it; any depth of nesting |
| `fork` | `id` of the chat this one was forked from. Not a subagent: it has its own life, appears next to it on screen, and the link looks different. Ignored if `parent` is set: a subagent cannot be a fork |
| `detail` | what it is doing now, a few words |
| `project` | repository name; only on root agents |
| `startedAt`, `endedAt` | Unix seconds; `endedAt` is required for `done`. It is the time of the last message, not the file's date |
| `alive` | `true` if the chat is still open: in the menu you can choose to keep such agents from disappearing |
| `open` | where a click leads |

`open` is one of three forms: `{"url": "app://chat/42"}`, `{"pid": 123}` — show the terminal tab with this process (the exact tab in iTerm2 and Terminal; for other programs, just the window), `{"run": ["codex", "resume", "42"], "cwd": "/path"}` — start it in a new terminal window. A subagent doesn't need `open`: the parent's chat will open.

Rules:

1. **Read only.** Don't change the settings or files of the agent you are watching. If there is no other way, ask the person.
2. First find where the agent stores sessions, and check against real files. Don't rely on memory of the format.
3. `asking` — only when the agent is actually stopped by a question or a permission request. A false alarm is worse than silence. If it just finished a turn, that is `done`.
4. Check once a second, and print only if the list has changed. Read large logs from the end.
5. The program runs only while the screen is open. Don't keep state in memory: take everything you need from disk at startup.

Built-in adapters already cover Claude Code (`claude-code`), Antigravity (`antigravity`), Codex (`codex`), OpenCode (`opencode`), Gemini CLI (`gemini-cli`), Cursor (`cursor`), Cline (`cline`), Roo Code (`roo-code`), Goose (`goose`), Pi (`pi`), GitHub Copilot CLI (`copilot-cli`), Hermes (`hermes`), and Aider (`aider`) in `Sources/VigilCore/`. Placing a custom adapter with the same `id` in `~/Library/Application Support/Vigil/adapters/` replaces the built-in one. Example — `Sources/VigilCore/ClaudeCode.swift`.

## The app itself

**Changed something — update the skills.** If the change touches agent data, states, commands, rules, or how something is drawn, check `skills/vigil-visual/SKILL.md`, `skills/vigil-connect/SKILL.md` and this guide in the same change: other agents work from them, and they will follow outdated advice literally. Then run `./build.sh`: copies of the skills and this guide are stored inside the app.

**A built-in visual or adapter.** Only for what ships with Vigil; your own goes in `~/Library/Application Support/Vigil`.

- Visual: a folder in `visuals/`, plus its `name` from `visual.json` translated in all 12 files in `sdk/strings/`.
- Adapter: a `PollingAdapter` subclass in `Sources/VigilCore` with its own `scan()`, plus a line in the `builtin` list in `Sources/Vigil/Engine.swift`. `HarnessSupport.swift` has `SQLiteReader` (read-only), `Processes.swift` finds running processes: no dependencies needed. Add tests on sample session files, and add the name to the lists of built-in adapters in this guide and in `skills/vigil-connect/SKILL.md`.

**What the tests require of text.** Every `tr("…")` key has a translation in `ru.json`. The other 11 files have the same set of keys: add a label to one, add it to all. There is no Cyrillic in `Sources/Vigil` and `Sources/VigilCore`, even in comments. Placeholders in a translation are the same as in the key.

`Sources/VigilCore` — model, adapters, settings. `Sources/Vigil` — window, hotkey, commands. `sdk` — what visuals load. `assets` — the app icon, drawn by `assets/icon.swift` (the command is at its top). Labels are `tr("English text {0}", value)` in Swift and `vigil.t(…)` on the page: the English text itself is the key, translations live in `sdk/strings/<language>.json`, and anything missing there is shown in English. Write code, comments and docs in English. New language — a new file and a line in `LANGS` in `sdk/vigil.js`. To preview: `VIGIL_LANG=de vigil shot garden --out a.png`. Checks: `swift run VigilTests` and `./vigil demo --check`, build: `./build.sh`.
