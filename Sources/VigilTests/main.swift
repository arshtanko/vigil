import Foundation
import SQLite3
@testable import VigilCore

var failed = 0
setenv("VIGIL_LANG", "en", 1) // English messages on any computer
func check(_ ok: Bool, _ what: String) { print(ok ? "✓" : "✗", what); if !ok { failed += 1 } }
let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent("vigil-tests-\(UUID().uuidString)"); defer { try? fm.removeItem(at: tmp) }
func write(_ path: String, _ text: String, age: Double = 0) { let u = tmp.appendingPathComponent(path); try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! text.write(to: u, atomically: true, encoding: .utf8); try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: u.path) }
func makeSQLite(_ path: String, _ statements: [String]) -> URL {
  let u = tmp.appendingPathComponent(path); try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
  var db: OpaquePointer?; guard sqlite3_open(u.path, &db) == SQLITE_OK, let h = db else { fatalError("sqlite open failed") }
  defer { sqlite3_close(h) }
  for sql in statements { var err: UnsafeMutablePointer<CChar>?; if sqlite3_exec(h, sql, nil, nil, &err) != SQLITE_OK { let m = err.map { String(cString: $0) } ?? "?"; sqlite3_free(err); fatalError("sqlite exec failed: \(m)\n\(sql)") } }
  return u
}
func sqlStr(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }
func js(_ o: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o, options: .withoutEscapingSlashes), as: UTF8.self) }
let now = Date().timeIntervalSince1970

// ── Log ──
func tool(_ msg: String, _ id: String, _ name: String, _ input: [String: Any] = [:]) -> String { js(["type": "assistant", "entrypoint": "cli", "cwd": "/x/repo", "message": ["id": msg, "role": "assistant", "content": [["type": "tool_use", "id": id, "name": name, "input": input]]]]) }
func result(_ id: String) -> String { js(["type": "user", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": "ok"]]]]) }
func text(_ msg: String) -> String { js(["type": "assistant", "message": ["id": msg, "role": "assistant", "content": [["type": "text", "text": "done"]]]]) }
let prompt = js(["type": "user", "message": ["role": "user", "content": "make"]])
func tail(_ rows: String...) -> Tail { var t = Tail(); _ = t.parse(rows.map { Data($0.utf8) }); return t }
check(tail(prompt).state == .thinking, "after a person's question the agent thinks")
check(tail(prompt, tool("m1", "t1", "Bash", ["description": "Build"])).state == .working, "a call with no answer — working")
check(tail(prompt, tool("m1", "t1", "Bash", ["description": "Build"])).detail == "Bash: Build", "visible what it's busy with")
check(tail(prompt, tool("m1", "t1", "Bash"), result("t1")).state == .thinking, "the tool's answer arrived — thinking")
check(tail(prompt, tool("m1", "t1", "Read"), tool("m1", "t2", "Bash", ["description": "Test"]), result("t1")).detail == "Bash: Test", "an unfinished one is visible among parallel calls")
check(tail(tool("m0", "t0", "Bash"), prompt, text("m1")).state == .thinking, "an old abandoned call doesn't count")
check(tail(prompt, tool("m1", "t1", "Agent", ["description": "x"])).state == .waiting, "started a subagent — waiting for it")
check(tail(prompt, tool("m1", "t1", "Agent", ["description": "x"]), tool("m1", "t2", "Agent", ["description": "y"])).state == .waiting, "started several at once — waiting for them")
check(tail(prompt, tool("m1", "t1", "Agent", ["description": "x"]), tool("m1", "t2", "Bash")).state == .working, "subagent and own tool — working")
check(tail(prompt, tool("m1", "t1", "AskUserQuestion")).state == .asking, "asked a question — waiting for the person")

// ── Claude Code ──
let P = "claude/projects/-x-repo/", live = "11111111-1111-4111-8111-111111111111", closed = "22222222-2222-4222-8222-222222222222", old = "33333333-3333-4333-8333-333333333333", prior = "44444444-4444-4444-8444-444444444444", aux = "55555555-5555-4555-8555-555555555555", term = "66666666-6666-4666-8666-666666666666", ask = "77777777-7777-4777-8777-777777777777", dead = "88888888-8888-4888-8888-888888888888"
func session(_ pid: Int, _ id: String, _ status: String, _ more: [String: Any] = [:]) { write("claude/sessions/\(pid).json", js(["pid": pid, "sessionId": id, "cwd": "/x/repo", "name": "Chat \(pid)", "status": status, "startedAt": (now - 600) * 1000, "statusUpdatedAt": (now - 5) * 1000].merging(more) { $1 })) }
session(1, live, "busy", ["hostSessionId": "local_abc", "entrypoint": "claude-desktop"]); session(2, term, "idle"); session(3, ask, "waiting"); session(4, dead, "busy")
write(P + live + ".jsonl", [prompt, tool("m1", "call1", "Agent", ["description": "x"])].joined(separator: "\n") + "\n")
write(P + "\(live)/subagents/agent-a.meta.json", js(["description": "First", "spawnDepth": 1, "toolUseId": "call1"])); write(P + "\(live)/subagents/agent-a.jsonl", [prompt, tool("m2", "call2", "Agent", ["description": "y"])].joined(separator: "\n") + "\n")
write(P + "\(live)/subagents/agent-b.meta.json", js(["description": "Nested", "spawnDepth": 2, "toolUseId": "call2"])); write(P + "\(live)/subagents/agent-b.jsonl", [prompt, tool("m3", "t9", "Read", ["file_path": "/x/repo/a.swift"])].joined(separator: "\n") + "\n")
write(P + "\(live)/subagents/agent-c.meta.json", js(["description": "Finished", "spawnDepth": 1, "toolUseId": "call0", "finished": true])); write(P + "\(live)/subagents/agent-c.jsonl", prompt + "\n", age: 60)
write(P + term + ".jsonl", [prompt, text("m")].joined(separator: "\n") + "\n"); write(P + ask + ".jsonl", [prompt, tool("m1", "p1", "Bash", ["description": "Delete"])].joined(separator: "\n") + "\n")
write(P + closed + ".jsonl", [prompt, text("m"), js(["type": "custom-title", "customTitle": "Closed chat", "sessionId": closed])].joined(separator: "\n").replacingOccurrences(of: "\"message\"", with: "\"entrypoint\":\"cli\",\"cwd\":\"/x/repo\",\"message\"") + "\n", age: 900)
write(P + old + ".jsonl", prompt + "\n", age: 90000); write(P + aux + ".jsonl", js(["type": "attachment", "entrypoint": "claude-desktop"]) + "\n", age: 60); write(P + prior + ".jsonl", tool("m", "z", "Bash") + "\n", age: 700)
write("desktop/acc/org/local_abc.json", js(["sessionId": "local_abc", "cliSessionId": live, "title": "From the app", "priorCliSessionIds": [prior]]))
let cc = ClaudeCodeAdapter(home: tmp.appendingPathComponent("claude"), desktop: tmp.appendingPathComponent("desktop"), keep: 3600, isAlive: { pid, _ in pid != 4 }), list = cc.scan(), by = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
check(by[live]?.state == .waiting && by[live]?.open?.url == "claude://code/continue?session=local_abc", "app chat: waiting for a subagent, leads to the app")
check(by[live]?.project == "repo", "project — folder name")
check(by["\(live)/agent-a"]?.state == .waiting && by["\(live)/agent-a"]?.parent == live, "first-level subagent under a session")
check(by["\(live)/agent-b"]?.parent == "\(live)/agent-a" && by["\(live)/agent-b"]?.detail == "Read: a.swift", "nested subagent under the one that started it")
check(by["\(live)/agent-c"]?.state == .done, "finished subagent")
check(by[term]?.state == .done && by[term]?.alive == true && by[term]?.open?.pid == 2, "terminal: turn finished, chat open, leads to the tab")
check(by[ask]?.state == .asking && by[ask]?.detail == "Bash: Delete", "permission request — waiting for the person, visible what for")
check(by[closed]?.name == "Closed chat" && by[closed]?.open?.run == ["claude", "--resume", closed], "closed chat from the terminal")
check(by[dead]?.alive != true, "a session without a process is not considered alive")
check(by[old] == nil && by[aux] == nil && by[prior] == nil, "old, service and continued logs are not shown")
check(ClaudeCodeAdapter.running(getpid(), now) && !ClaudeCodeAdapter.running(getpid(), 1000), "a foreign process with the same number is not taken for a session")

// Terminal closed: the session file disappeared, but the name must stay
try! fm.removeItem(at: tmp.appendingPathComponent("claude/sessions/3.json"))
check(cc.scan().first { $0.id == ask }?.name == "Chat 3", "closed chat keeps its name")
check(ClaudeCodeAdapter(home: tmp.appendingPathComponent("claude"), desktop: tmp.appendingPathComponent("desktop"), keep: 3600, isAlive: { _, _ in false }).scan().first { $0.id == ask }?.name == "make", "without a name, the first message is used")

// The chat ended long ago, but its file is fresh: the app touches the file when the chat is merely opened
let far = "99999999-9999-4999-8999-999999999999", twin = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", night = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", stamp = { (ago: Double) -> String in let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: Date(timeIntervalSince1970: now - ago)) }
let dated = { (row: String, ago: Double) in row.replacingOccurrences(of: "\"message\"", with: "\"timestamp\":\"\(stamp(ago))\",\"entrypoint\":\"cli\",\"cwd\":\"/x/repo\",\"message\"") }
write(P + far + ".jsonl", [dated(prompt, 90000), dated(text("m"), 89000), js(["type": "custom-title", "customTitle": "Long ago"])].joined(separator: "\n") + "\n", age: 30)
session(5, twin, "idle", ["hostSessionId": "local_twin"]); write(P + twin + ".jsonl", [dated(prompt, 700), dated(text("m"), 600)].joined(separator: "\n") + "\n")
write("desktop/acc/org/local_twin.json", js(["sessionId": "local_twin", "cliSessionId": twin, "title": "Fork", "forkedFromSessionId": "local_abc"]))
session(6, night, "idle"); write(P + night + ".jsonl", [prompt, tool("m1", "b1", "Bash", ["description": "Old", "run_in_background": true]), js(["type": "user", "message": ["role": "user", "content": "<task-notification>\n<tool-use-id>b1</tool-use-id>"]]), tool("m2", "b2", "Bash", ["description": "Assembly", "run_in_background": true]), result("b2"), text("m3")].joined(separator: "\n") + "\n")
let fresh = ClaudeCodeAdapter(home: tmp.appendingPathComponent("claude"), desktop: tmp.appendingPathComponent("desktop"), keep: 3600, isAlive: { pid, _ in pid != 4 }, background: { $0 == 6 }).scan(), one = { (id: String) in fresh.first { $0.id == id } }
check(one(far) == nil, "end time is the last message, not the file date")
check(abs((one(twin)?.endedAt ?? 0) - (now - 600)) < 2, "an open chat fades from its last message")
check(one(twin)?.fork == live && one(twin)?.parent == nil, "a forked chat knows which one it came from and stays independent")
check(one(night)?.state == .waiting && one(night)?.detail == "Bash: Assembly" && one(night)?.endedAt == nil, "waits for a background command — not finished, visible which one")
let shell = Process(); shell.executableURL = URL(fileURLWithPath: "/bin/sh"); shell.arguments = ["-c", ": /shell-snapshots/snapshot-test; sleep 20; :"]; try! shell.run(); usleep(200_000)
check(Processes.background(getpid()), "background command found among child processes"); shell.terminate(); shell.waitUntilExit()
let server = Process(); server.executableURL = URL(fileURLWithPath: "/bin/sh"); server.arguments = ["-c", ": /shell-snapshots/snapshot-test; /usr/bin/nc -l 127.0.0.1 0; :"]; try! server.run(); usleep(400_000)
check(!Processes.background(getpid()), "nobody waits for a server listening on a port"); Processes.children(server.processIdentifier).forEach { kill($0, SIGTERM) }; server.terminate(); server.waitUntilExit()

// ── Forest ──
var clock = 10_000.0; let store = Store(keep: 100, now: { clock })
store.put([Agent(id: "a", name: " A name\non two lines ", state: .thinking, open: OpenTarget(pid: 7)), Agent(id: "b", parent: "a", name: "b", state: .done, endedAt: 9_950), Agent(id: "c", parent: "none", name: "v", state: .working), Agent(id: "x", parent: "y", name: "x", state: .working), Agent(id: "y", parent: "x", name: "y", state: .working)], from: "t")
var c = store.refresh()
check(c.changed.count == 5 && c.gone.isEmpty, "the first time, everything arrives")
check(store.items["t:a"]?.agent.name == "A name on two lines", "name on one line")
check(store.items["t:c"]?.agent.parent == nil, "without a parent becomes a root")
check(["x", "y"].contains { store.items["t:\($0)"]?.agent.parent == nil }, "the ring is broken")
check(store.target(for: "t:b")?.pid == 7 && store.target(for: "t:c") == nil, "a subagent's parent chat opens")
check(store.json(store.items["t:a"]!)["open"] == nil && store.json(store.items["t:a"]!)["pid"] == nil, "the visual doesn't see how the chat is opened")
check(store.refresh().isEmpty, "without changes nothing arrives")
clock = 10_051; c = store.refresh(); check(c.gone == ["t:b"], "a finished one disappears when its time runs out")
store.put([Agent(id: "p", name: "p", state: .done, endedAt: 1), Agent(id: "k", parent: "p", name: "k", state: .working), Agent(id: "l", name: "l", state: .done, endedAt: 1, alive: true)], from: "t"); _ = store.refresh()
check(store.items["t:p"] != nil && store.items["t:l"] == nil, "the parent of a running one stays, and a long-finished open chat goes away")
store.keepOpen = true; _ = store.refresh(); check(store.items["t:l"] != nil, "the setting keeps open chats"); store.keepOpen = false
store.put([Agent(id: "o", name: "o", state: .working), Agent(id: "f", fork: "o", name: "f", state: .working), Agent(id: "x", fork: "none", name: "x", state: .working), Agent(id: "u", fork: "v", name: "u", state: .working), Agent(id: "v", fork: "u", name: "v", state: .working)], from: "t"); _ = store.refresh()
check(store.items["t:f"]?.agent.fork == "t:o" && store.items["t:x"]?.agent.fork == nil && [store.items["t:u"], store.items["t:v"]].filter { $0?.agent.fork != nil }.count == 1, "a fork leads to a chat that is on screen and doesn't close into a ring")

// ── Adapters, visuals, settings ──
func problem(_ s: String) -> String { do { _ = try ProcessAdapter.parse(Data(s.utf8)); return "" } catch { return "\(error)" } }
check(problem(#"{"agents":[{"id":"1","name":"a","state":"done"}]}"#) == "", "the correct adapter line")
check(problem(#"{"agents":[{"id":"1","state":"done"}]}"#).contains("no field name"), "clear which field is missing")
check(problem(#"{"agents":[{"id":"1","name":"a","state":"sleep"}]}"#).contains("asking"), "clear which states there are")
write("res/sdk/vigil.js", "1"); write("res/visuals/one/visual.json", #"{"api":1,"id":"one","name":"One"}"#); write("res/visuals/one/index.html", "x"); write("res/secret.txt", "x")
write("user/visuals/one/visual.json", #"{"api":1,"id":"one","name":"My"}"#); write("user/visuals/one/index.html", "y"); write("user/visuals/bad/visual.json", #"{"api":1,"id":"other","name":"?"}"#)
try! fm.createSymbolicLink(at: tmp.appendingPathComponent("res/visuals/one/link.txt"), withDestinationURL: tmp.appendingPathComponent("res/secret.txt"))
let lib = Library(resources: tmp.appendingPathComponent("res"), user: tmp.appendingPathComponent("user")), builtin = [try! Library.visual(at: tmp.appendingPathComponent("res/visuals/one"), own: false)]
check(lib.visuals().map(\.name) == ["My"], "a custom visual replaces the built-in one, a broken one isn't shown")
check(lib.file("/sdk/vigil.js", visuals: builtin) != nil && lib.file("/visuals/one/", visuals: builtin)?.lastPathComponent == "index.html", "visual and SDK files are available")
check(["/visuals/one/../../secret.txt", "/visuals/one/link.txt", "/secret.txt", "/visuals/two/index.html"].allSatisfy { lib.file($0, visuals: builtin) == nil }, "can't leave its own folder, including via a link")
check(Hotkey("ctrl+alt+l") == Hotkey("Control + Option + L") && Hotkey("ctrl+alt+l")?.label == "⌃⌥L", "keyboard shortcut")
check(Hotkey("l") == nil && Hotkey("shift+l") == nil && Hotkey("ctrl+é") == nil && Hotkey("f6") != nil, "a shortcut that would get in the way of typing is not accepted")
let cfg = tmp.appendingPathComponent("user/config.json"); write("user/config.json", #"{"mine":1,"visual":"one"}"#); try! Config.set("visual", "two", in: cfg)
check(Config(cfg).visual == "two" && (try! String(contentsOf: cfg, encoding: .utf8)).contains("mine"), "the menu changes only its own settings field")
check(Config(cfg).isAdapterEnabled("codex") && Config(cfg).disabledAdapters.isEmpty, "all harnesses are enabled by default")
try! Config.set("disabledAdapters", ["aider", "codex"], in: cfg)
let cfg2 = Config(cfg)
check(!cfg2.isAdapterEnabled("codex") && !cfg2.isAdapterEnabled("aider") && cfg2.isAdapterEnabled("claude-code") && cfg2.visual == "two", "disabledAdapters persists and toggles individual harnesses")
write("user/config.json", "{ broken"); check((try? Config.set("visual", "x", in: cfg)) == nil && (try! String(contentsOf: cfg, encoding: .utf8)) == "{ broken", "a broken settings file is not overwritten")

// ── Top-10 Harnesses ──
let isoNow = { (ago: Double) -> String in let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: Date(timeIntervalSince1970: now - ago)) }
let nowMs = Int64(now * 1000)

// 1. Codex
let codexDir = tmp.appendingPathComponent("codex")
let cxRoot = "01a2a42e-1111-7000-8000-000000000001", cxSub = "01a2a42e-2222-7000-8000-000000000002", cxAsk = "01a2a42e-3333-7000-8000-000000000003", cxFork = "01a2a42e-4444-7000-8000-000000000004"
let cxRootPath = tmp.appendingPathComponent("codex/sessions/2026/12/29/rollout-\(cxRoot).jsonl").path
let cxSubPath = tmp.appendingPathComponent("codex/sessions/2026/12/29/rollout-\(cxSub).jsonl").path
let cxAskPath = tmp.appendingPathComponent("codex/sessions/2026/12/29/rollout-\(cxAsk).jsonl").path
let cxForkPath = tmp.appendingPathComponent("codex/sessions/2026/12/29/rollout-\(cxFork).jsonl").path
write("codex/sessions/2026/12/29/rollout-\(cxRoot).jsonl", [
  js(["timestamp": isoNow(120), "type": "session_meta", "payload": ["id": cxRoot, "cwd": "/work/atlas", "timestamp": isoNow(120)]]),
  js(["timestamp": isoNow(30), "type": "event_msg", "payload": ["type": "task_complete", "completed_at": Int(now - 30)]]),
].joined(separator: "\n") + "\n")
write("codex/sessions/2026/12/29/rollout-\(cxSub).jsonl", [
  js(["timestamp": isoNow(60), "type": "session_meta", "payload": ["id": cxSub, "cwd": "/work/atlas", "source": ["subagent": ["thread_spawn": ["parent_thread_id": cxRoot]]]]]),
  js(["timestamp": isoNow(5), "type": "response_item", "payload": ["type": "function_call", "call_id": "c1", "name": "shell_command", "arguments": js(["command": "swift test"])]]),
].joined(separator: "\n") + "\n")
write("codex/sessions/2026/12/29/rollout-\(cxAsk).jsonl", [
  js(["timestamp": isoNow(50), "type": "session_meta", "payload": ["id": cxAsk, "cwd": "/work/bridge"]]),
  js(["timestamp": isoNow(4), "type": "event_msg", "payload": ["type": "exec_approval_request", "command": ["rm", "-rf", "dist"]]]),
].joined(separator: "\n") + "\n")
write("codex/sessions/2026/12/29/rollout-\(cxFork).jsonl", [
  js(["timestamp": isoNow(40), "type": "session_meta", "payload": ["id": cxFork, "cwd": "/work/atlas", "forked_from_id": cxRoot]]),
  js(["timestamp": isoNow(20), "type": "event_msg", "payload": ["type": "task_complete", "completed_at": Int(now - 20)]]),
].joined(separator: "\n") + "\n")
_ = makeSQLite("codex/state_5.sqlite", [
  "CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, created_at INTEGER, updated_at INTEGER, cwd TEXT, title TEXT, archived INTEGER DEFAULT 0, first_user_message TEXT, attached_thread_parent_id TEXT);",
  "CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT);",
  "INSERT INTO threads VALUES (\(sqlStr(cxRoot)), \(sqlStr(cxRootPath)), \(Int(now - 120)), \(Int(now - 30)), '/work/atlas', 'Codex main', 0, 'Fix build', NULL);",
  "INSERT INTO threads VALUES (\(sqlStr(cxSub)), \(sqlStr(cxSubPath)), \(Int(now - 60)), \(Int(now - 5)), '/work/atlas', 'Run tests', 0, 'Run tests', NULL);",
  "INSERT INTO threads VALUES (\(sqlStr(cxAsk)), \(sqlStr(cxAskPath)), \(Int(now - 50)), \(Int(now - 4)), '/work/bridge', 'Clean build', 0, 'Clean', NULL);",
  "INSERT INTO threads VALUES (\(sqlStr(cxFork)), \(sqlStr(cxForkPath)), \(Int(now - 40)), \(Int(now - 20)), '/work/atlas', 'Alt approach', 0, 'Try alt', NULL);",
  "INSERT INTO thread_spawn_edges VALUES (\(sqlStr(cxRoot)), \(sqlStr(cxSub)), 'running');",
])
let cxLive = CodexAdapter(home: codexDir, keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 701, args: "codex", cwd: "/work/atlas"), Processes.Entry(pid: 702, args: "codex", cwd: "/work/bridge")] }).scan()
let cxBy = Dictionary(uniqueKeysWithValues: cxLive.map { ($0.id, $0) })
check(cxBy[cxRoot]?.state == .waiting && cxBy[cxRoot]?.open?.pid == 701 && cxBy[cxRoot]?.project == "atlas", "Codex: parent waits for active subagent and opens terminal tab")
check(cxBy[cxSub]?.state == .working && cxBy[cxSub]?.parent == cxRoot && (cxBy[cxSub]?.detail ?? "").contains("swift test"), "Codex: subagent working with tool detail")
check(cxBy[cxAsk]?.state == .asking && (cxBy[cxAsk]?.detail ?? "").contains("rm -rf dist"), "Codex: approval request maps to asking")
check(cxBy[cxFork]?.state == .done && cxBy[cxFork]?.fork == cxRoot && cxBy[cxFork]?.endedAt != nil, "Codex: fork linked and completed with endedAt")
let cxDead = CodexAdapter(home: codexDir, keep: 3600, now: { now }, liveProcs: { [] }).scan()
check(cxDead.allSatisfy { $0.state == .done && $0.endedAt != nil } && cxDead.first { $0.id == cxRoot }?.open?.run == ["codex", "resume", cxRoot], "Codex: closed process resolves to done with resume command")

// 2. OpenCode
let ocDir = tmp.appendingPathComponent("opencode")
_ = makeSQLite("opencode/opencode.db", [
  "CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT, title TEXT, time_created INTEGER, time_updated INTEGER, time_archived INTEGER);",
  "CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, data TEXT);",
  "CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT, session_id TEXT, time_created INTEGER, data TEXT);",
  "INSERT INTO session VALUES ('ses_1', NULL, '/work/comet', 'API refactor', \(nowMs - 90_000), \(nowMs - 5_000), NULL);",
  "INSERT INTO session VALUES ('ses_sub', 'ses_1', '/work/comet', 'Explore routes', \(nowMs - 40_000), \(nowMs - 3_000), NULL);",
  "INSERT INTO session VALUES ('ses_ask', NULL, '/work/comet', 'Confirm deploy', \(nowMs - 30_000), \(nowMs - 2_000), NULL);",
  "INSERT INTO message VALUES ('m1', 'ses_1', \(nowMs - 10_000), \(sqlStr(js(["role": "assistant", "time": ["created": nowMs - 10_000, "completed": nowMs - 5_000]]))));",
  "INSERT INTO message VALUES ('m2', 'ses_sub', \(nowMs - 8_000), \(sqlStr(js(["role": "assistant", "time": ["created": nowMs - 8_000]]))));",
  "INSERT INTO part VALUES ('p2', 'm2', 'ses_sub', \(nowMs - 3_000), \(sqlStr(js(["type": "tool", "tool": "bash", "state": ["status": "running", "title": "Run pytest", "input": ["command": "pytest"]]]))));",
  "INSERT INTO message VALUES ('m3', 'ses_ask', \(nowMs - 5_000), \(sqlStr(js(["role": "assistant", "time": ["created": nowMs - 5_000]]))));",
  "INSERT INTO part VALUES ('p3', 'm3', 'ses_ask', \(nowMs - 2_000), \(sqlStr(js(["type": "tool", "tool": "question", "state": ["status": "pending", "title": "Deploy to prod?", "input": [:]]]))));",
])
let ocLive = OpenCodeAdapter(root: ocDir, keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 710, args: "opencode", cwd: "/work/comet")] }).scan()
let ocBy = Dictionary(uniqueKeysWithValues: ocLive.map { ($0.id, $0) })
check(ocBy["ses_1"]?.state == .waiting && ocBy["ses_sub"]?.parent == "ses_1" && ocBy["ses_sub"]?.state == .working && ocBy["ses_sub"]?.detail == "Run pytest", "OpenCode: SQLite parent waiting on working subagent")
check(ocBy["ses_ask"]?.state == .asking && ocBy["ses_ask"]?.detail == "Deploy to prod?", "OpenCode: pending question tool maps to asking")
let ocDead = OpenCodeAdapter(root: ocDir, keep: 3600, now: { now }, liveProcs: { [] }).scan()
check(ocDead.allSatisfy { $0.state == .done } && ocDead.first { $0.id == "ses_1" }?.open?.run == ["opencode", "-s", "ses_1"], "OpenCode: dead process resolves to done with resume command")

// 3. Gemini CLI
let gmDir = tmp.appendingPathComponent("gemini")
write("gemini/projects.json", js(["projects": ["/work/delta": "hash123"]]))
write("gemini/tmp/hash123/chats/session-g1.jsonl", [
  js(["type": "session_metadata", "id": "g-sess-1", "timestamp": nowMs - 60_000, "title": "Index search"]),
  js(["type": "message", "id": "u1", "role": "user", "content": "Build search", "timestamp": nowMs - 55_000]),
  js(["type": "message", "id": "a1", "role": "model", "timestamp": nowMs - 4_000, "toolCalls": [["name": "run_shell_command", "status": "executing", "args": ["command": "npm test"]]]]),
].joined(separator: "\n") + "\n")
write("gemini/tmp/hash123/chats/session-g2.json", js([
  "sessionId": "g-sess-2", "startTime": isoNow(100), "lastUpdated": isoNow(10),
  "messages": [
    ["type": "user", "content": "Check schema", "timestamp": isoNow(100)],
    ["type": "gemini", "content": "All good", "timestamp": isoNow(10)],
  ],
]))
let gmLive = GeminiCLIAdapter(home: gmDir, keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 720, args: "node /usr/local/bin/gemini", cwd: "/work/delta")] }).scan()
let gmBy = Dictionary(uniqueKeysWithValues: gmLive.map { ($0.id, $0) })
check(gmBy["g-sess-1"]?.state == .working && gmBy["g-sess-1"]?.project == "delta" && (gmBy["g-sess-1"]?.detail ?? "").contains("npm test"), "Gemini CLI: JSONL executing tool and projects.json resolution")
check(gmBy["g-sess-2"]?.state == .done && gmBy["g-sess-2"]?.name == "Check schema" && gmBy["g-sess-2"]?.endedAt != nil, "Gemini CLI: legacy JSON completed session")

// 4. Cursor (IDE + CLI)
let curDB = makeSQLite("cursor/state.vscdb", [
  "CREATE TABLE cursorDiskKV (key TEXT PRIMARY KEY, value TEXT);",
  "INSERT INTO cursorDiskKV VALUES ('composerData:c1', \(sqlStr(js(["composerId": "c1", "name": "Fix auth", "status": "generating", "createdAt": nowMs - 40_000, "lastUpdatedAt": nowMs - 3_000, "workspaceUri": "file:///work/ember", "fullConversationHeadersOnly": [["bubbleId": "b1"]]]))));",
  "INSERT INTO cursorDiskKV VALUES ('bubbleId:c1:b1', \(sqlStr(js(["type": 2, "toolFormerData": ["name": "run_terminal_cmd", "status": "waiting_for_approval", "params": ["command": "git push"]]]))));",
  "INSERT INTO cursorDiskKV VALUES ('composerData:c2', \(sqlStr(js(["composerId": "c2", "name": "Docs cleanup", "status": "completed", "createdAt": nowMs - 80_000, "lastUpdatedAt": nowMs - 30_000, "forkedFrom": "c1", "workspaceUri": "file:///work/ember"]))));",
])
write("cursor-cli/ws1/chat1/meta.json", js(["id": "chat1", "name": "CLI refactor", "cwd": "/work/ember", "status": "running", "createdAt": nowMs - 20_000, "updatedAt": nowMs - 2_000]))
let curLive = CursorAdapter(ideDB: curDB, cliRoot: tmp.appendingPathComponent("cursor-cli"), keep: 3600, now: { now }, liveProcs: {
  [Processes.Entry(pid: 730, args: "/Applications/Cursor.app/Contents/MacOS/Cursor"), Processes.Entry(pid: 731, args: "cursor-agent", cwd: "/work/ember")]
}).scan()
let curBy = Dictionary(uniqueKeysWithValues: curLive.map { ($0.id, $0) })
check(curBy["c1"]?.state == .asking && (curBy["c1"]?.detail ?? "").contains("git push") && curBy["c1"]?.project == "ember", "Cursor IDE: composer waiting for approval via bubble toolFormerData")
check(curBy["c2"]?.state == .done && curBy["c2"]?.fork == "c1" && (curBy["c2"]?.open?.url ?? "").hasPrefix("cursor://file"), "Cursor IDE: completed forked composer with cursor:// open target")
check(curBy["cli/chat1"]?.state == .thinking && curBy["cli/chat1"]?.open?.pid == 731, "Cursor CLI: active cursor-agent session")

// 5 & 6. Cline + Roo Code
let clineTasks = tmp.appendingPathComponent("cline/tasks")
write("cline/tasks/t-done/ui_messages.json", js([
  ["ts": nowMs - 50_000, "type": "say", "say": "task", "text": "Migrate SQL"],
  ["ts": nowMs - 10_000, "type": "ask", "ask": "completion_result", "text": "Done!"],
]))
write("cline/tasks/t-ask/ui_messages.json", js([
  ["ts": nowMs - 30_000, "type": "say", "say": "task", "text": "Deploy staging"],
  ["ts": nowMs - 2_000, "type": "ask", "ask": "command", "text": "terraform apply"],
]))
let clLive = ClineAdapter(variant: .cline, sources: [.init(tasksDir: clineTasks, urlScheme: "vscode", procMatch: "Visual Studio Code.app")], keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 740, args: "/Applications/Visual Studio Code.app/Contents/MacOS/Electron")] }).scan()
let clBy = Dictionary(uniqueKeysWithValues: clLive.map { ($0.id, $0) })
check(clBy["t-done"]?.state == .done && clBy["t-done"]?.endedAt != nil, "Cline: ask completion_result is done, not false asking")
check(clBy["t-ask"]?.state == .asking && (clBy["t-ask"]?.detail ?? "").contains("terraform apply"), "Cline: ask command maps to asking")

let rooTasks = tmp.appendingPathComponent("roo/tasks")
write("roo/tasks/r-parent/ui_messages.json", js([
  ["ts": nowMs - 60_000, "type": "say", "say": "task", "text": "Build dashboard"],
  ["ts": nowMs - 20_000, "type": "say", "say": "completion_result", "text": "Waiting"],
]))
write("roo/tasks/r-child/ui_messages.json", js([
  ["ts": nowMs - 30_000, "type": "say", "say": "task", "text": "Write chart component"],
  ["ts": nowMs - 2_000, "type": "say", "say": "tool", "partial": true, "text": js(["tool": "editedExistingFile", "path": "/work/fjord/Chart.tsx"])],
]))
write("roo/tasks/r-child/task_metadata.json", js(["parentTaskId": "r-parent", "workspace": "/work/fjord"]))
let rooLive = ClineAdapter(variant: .rooCode, sources: [.init(tasksDir: rooTasks, urlScheme: "vscode", procMatch: "Visual Studio Code.app")], keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 740, args: "/Applications/Visual Studio Code.app/Contents/MacOS/Electron")] }).scan()
let rooBy = Dictionary(uniqueKeysWithValues: rooLive.map { ($0.id, $0) })
check(rooBy["r-parent"]?.state == .waiting && rooBy["r-child"]?.parent == "r-parent" && rooBy["r-child"]?.state == .working && (rooBy["r-child"]?.detail ?? "").contains("Chart.tsx"), "Roo Code: subtask parentTaskId tree and parent waiting state")

// 7. Goose
let gooseDir = tmp.appendingPathComponent("goose")
_ = makeSQLite("goose/sessions.db", [
  "CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT, description TEXT, working_dir TEXT, created_at TEXT, updated_at TEXT);",
  "CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT, role TEXT, content_json TEXT, created_timestamp INTEGER);",
  "INSERT INTO sessions VALUES ('20261229_1', 'Fix CI', '', '/work/grove', \(sqlStr(isoNow(80))), \(sqlStr(isoNow(3))));",
  "INSERT INTO sessions VALUES ('20261229_2', 'Approve shell', '', '/work/grove', \(sqlStr(isoNow(50))), \(sqlStr(isoNow(2))));",
  "INSERT INTO messages (session_id, role, content_json, created_timestamp) VALUES ('20261229_1', 'assistant', \(sqlStr(js([["type": "toolRequest", "id": "tr1", "toolCall": ["value": ["name": "developer__shell", "arguments": ["command": "cargo test"]]]]]))), \(Int(now - 3)));",
  "INSERT INTO messages (session_id, role, content_json, created_timestamp) VALUES ('20261229_2', 'assistant', \(sqlStr(js([["type": "toolConfirmationRequest", "id": "tc1", "toolName": "shell", "arguments": ["command": "rm -f tmp"]]]))), \(Int(now - 2)));",
])
let gooseLive = GooseAdapter(sessionsDir: gooseDir, keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 750, args: "goose session", cwd: "/work/grove")] }).scan()
let gooseBy = Dictionary(uniqueKeysWithValues: gooseLive.map { ($0.id, $0) })
check(gooseBy["20261229_1"]?.state == .working && gooseBy["20261229_1"]?.project == "grove" && (gooseBy["20261229_1"]?.detail ?? "").contains("cargo test"), "Goose: SQLite toolRequest working state")
check(gooseBy["20261229_2"]?.state == .asking && (gooseBy["20261229_2"]?.detail ?? "").contains("rm -f tmp"), "Goose: toolConfirmationRequest maps to asking")

// 8. Pi
let piDir = tmp.appendingPathComponent("pi")
let piOrig = tmp.appendingPathComponent("pi/--work-harbor--/2026-12-29_orig.jsonl")
write("pi/--work-harbor--/2026-12-29_orig.jsonl", [
  js(["type": "session", "version": 3, "id": "pi-orig", "timestamp": isoNow(100), "cwd": "/work/harbor"]),
  js(["type": "message", "id": "n1", "parentId": NSNull(), "timestamp": isoNow(95), "message": ["role": "user", "content": "Refactor parser"]]),
  js(["type": "message", "id": "n2", "parentId": "n1", "timestamp": isoNow(20), "message": ["role": "assistant", "stopReason": "stop", "content": [["type": "text", "text": "Done"]]]]),
].joined(separator: "\n") + "\n")
write("pi/--work-harbor--/2026-12-29_fork.jsonl", [
  js(["type": "session", "version": 3, "id": "pi-fork", "timestamp": isoNow(30), "cwd": "/work/harbor", "parentSession": piOrig.path]),
  js(["type": "session_info", "id": "si1", "parentId": NSNull(), "timestamp": isoNow(25), "name": "Fast parser branch"]),
  js(["type": "message", "id": "f1", "parentId": NSNull(), "timestamp": isoNow(15), "message": ["role": "user", "content": "Try zero-copy"]]),
  js(["type": "message", "id": "f2", "parentId": "f1", "timestamp": isoNow(3), "message": ["role": "assistant", "stopReason": "toolUse", "content": [["type": "toolCall", "id": "tc9", "name": "bash", "arguments": ["command": "npm run bench"]]]]]),
].joined(separator: "\n") + "\n")
let piLive = PiAdapter(sessionsDir: piDir, keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 760, args: "node /usr/local/bin/pi", cwd: "/work/harbor")] }).scan()
let piBy = Dictionary(uniqueKeysWithValues: piLive.map { ($0.id, $0) })
check(piBy["pi-orig"]?.state == .done && piBy["pi-orig"]?.name == "Refactor parser" && piBy["pi-orig"]?.project == "harbor", "Pi: completed tree JSONL session")
check(piBy["pi-fork"]?.state == .working && piBy["pi-fork"]?.fork == "pi-orig" && piBy["pi-fork"]?.name == "Fast parser branch" && (piBy["pi-fork"]?.detail ?? "").contains("npm run bench"), "Pi: forked session via parentSession with custom name and active toolCall")

// 9. GitHub Copilot CLI
let cpDir = tmp.appendingPathComponent("copilot")
write("copilot/cp-1/workspace.yaml", "cwd: /work/orbit\nrepository: org/orbit\nsummary: Harden webhooks\n")
write("copilot/cp-1/events.jsonl", [
  js(["id": "e1", "type": "session.start", "timestamp": isoNow(90), "data": ["sessionId": "cp-1", "context": ["cwd": "/work/orbit"]]]),
  js(["id": "e2", "type": "assistant.turn_start", "timestamp": isoNow(20), "data": [:]]),
  js(["id": "e3", "type": "subagent.started", "timestamp": isoNow(10), "data": ["subagentId": "sub1", "description": "Audit signatures", "agentType": "explore"]]),
  js(["id": "e4", "type": "assistant.turn_end", "timestamp": isoNow(5), "data": [:]]),
].joined(separator: "\n") + "\n")
let cpLive = CopilotCLIAdapter(sessionRoot: cpDir, keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 770, args: "copilot", cwd: "/work/orbit")] }).scan()
let cpBy = Dictionary(uniqueKeysWithValues: cpLive.map { ($0.id, $0) })
check(cpBy["cp-1"]?.state == .waiting && cpBy["cp-1"]?.name == "Harden webhooks" && cpBy["cp-1"]?.project == "orbit", "Copilot CLI: workspace.yaml metadata and parent waiting on subagent")
check(cpBy["cp-1/sub1"]?.parent == "cp-1" && cpBy["cp-1/sub1"]?.state == .working && cpBy["cp-1/sub1"]?.name == "Audit signatures", "Copilot CLI: subagent.started child agent")

// 10. Hermes Agent
let hmDir = tmp.appendingPathComponent("hermes")
_ = makeSQLite("hermes/state.db", [
  "CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT, title TEXT, started_at REAL, ended_at REAL, parent_session_id TEXT, cwd TEXT);",
  "CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT, role TEXT, content TEXT, tool_calls TEXT, tool_name TEXT, timestamp REAL);",
  "INSERT INTO sessions VALUES ('h1', 'cli', 'Research benchmarks', \(now - 90), NULL, NULL, '/work/nova');",
  "INSERT INTO sessions VALUES ('h2', 'subagent', 'Crawl docs', \(now - 40), NULL, 'h1', '/work/nova');",
  "INSERT INTO sessions VALUES ('h3', 'cli', 'Finished run', \(now - 120), \(now - 50), 'h1', '/work/nova');",
  "INSERT INTO messages (session_id, role, content, tool_calls, tool_name, timestamp) VALUES ('h1', 'assistant', 'Done thinking', NULL, NULL, \(now - 20));",
  "INSERT INTO messages (session_id, role, content, tool_calls, tool_name, timestamp) VALUES ('h2', 'assistant', '', \(sqlStr(js([["id": "c1", "function": ["name": "web_search", "arguments": ["query": "sqlite wal"]]]]))), NULL, \(now - 3));",
])
let hmLive = HermesAdapter(home: hmDir, keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 780, args: "python3 /usr/local/bin/hermes", cwd: "/work/nova")] }).scan()
let hmBy = Dictionary(uniqueKeysWithValues: hmLive.map { ($0.id, $0) })
check(hmBy["h1"]?.state == .waiting && hmBy["h2"]?.parent == "h1" && hmBy["h2"]?.state == .working && (hmBy["h2"]?.detail ?? "").contains("sqlite wal"), "Hermes: SQLite subagent tree and active tool call")
check(hmBy["h3"]?.state == .done && hmBy["h3"]?.fork == "h1" && hmBy["h3"]?.endedAt != nil, "Hermes: branched CLI session linked as fork with endedAt")

// 11. Aider
let aiderRepo = tmp.appendingPathComponent("aider-repo")
write("aider-repo/.aider.chat.history.md", "# aider chat started at 2026-12-29 14:55:00\n\n#### Refactor cache layer\n")
let aiAdapter = AiderAdapter(keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 790, args: "python3 /opt/homebrew/bin/aider", cwd: aiderRepo.path)] })
let aiLive = aiAdapter.scan()
check(aiLive.count == 1 && aiLive[0].state == .thinking && aiLive[0].name == "Refactor cache layer" && aiLive[0].open?.pid == 790, "Aider: live process detects thinking state and prompt title")

// 12. Antigravity
let agDir = tmp.appendingPathComponent("antigravity")
let agTimeStr = { (ago: Double) -> String in
  let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
  return f.string(from: Date(timeIntervalSince1970: now - ago)) + "123+00:00"
}
_ = makeSQLite("antigravity/conversation_summaries.db", [
  "CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT, preview TEXT, agent_name TEXT, last_modified_time DATETIME, workspace_uris TEXT, status TEXT, source TEXT, parent_conversation_id TEXT, not_fully_idle NUMERIC, killed NUMERIC, last_user_input_time DATETIME);",
  "INSERT INTO conversation_summaries VALUES ('ag-main', 'Build visual', '', '', \(sqlStr(agTimeStr(3))), '[\"file:///work/vigil\"]', 'CASCADE_RUN_STATUS_RUNNING', '', '', 1, 0, \(sqlStr(agTimeStr(90))));",
  "INSERT INTO conversation_summaries VALUES ('ag-sub', 'Audit shaders', '', 'research', \(sqlStr(agTimeStr(2))), '[\"file:///work/vigil\"]', 'CASCADE_RUN_STATUS_RUNNING', '', 'ag-main', 1, 0, '0001-01-01 00:00:00+00:00');",
  "INSERT INTO conversation_summaries VALUES ('ag-sub-done', '', '', 'research', '0001-01-01 00:00:00+00:00', '[\"file:///work/vigil\"]', 'CASCADE_RUN_STATUS_IDLE', '', 'ag-main', 0, 0, '0001-01-01 00:00:00+00:00');",
  "INSERT INTO conversation_summaries VALUES ('ag-ghost', '', '', 'sheptok', '0001-01-01 00:00:00+00:00', '[\"file:///work/vigil\"]', 'CASCADE_RUN_STATUS_IDLE', '', '', 0, 0, '0001-01-01 00:00:00+00:00');",
  "INSERT INTO conversation_summaries VALUES ('ag-aged-parent', 'Long chat', '', '', \(sqlStr(agTimeStr(7200))), '[\"file:///work/vigil\"]', 'CASCADE_RUN_STATUS_IDLE', '', '', 0, 0, \(sqlStr(agTimeStr(7300))));",
  "INSERT INTO conversation_summaries VALUES ('ag-aged-child', '', '', 'browser', \(sqlStr(agTimeStr(3))), '[\"file:///work/vigil\"]', 'CASCADE_RUN_STATUS_RUNNING', '', 'ag-aged-parent', 1, 0, '0001-01-01 00:00:00+00:00');",
  "INSERT INTO conversation_summaries VALUES ('ag-ask', 'Clarify scope', '', '', \(sqlStr(agTimeStr(4))), '[\"file:///work/vigil\"]', 'CASCADE_RUN_STATUS_RUNNING', '', '', 1, 0, \(sqlStr(agTimeStr(40))));",
  "INSERT INTO conversation_summaries VALUES ('ag-done', 'Old chat', '', '', \(sqlStr(agTimeStr(60))), '[\"file:///work/vigil\"]', 'CASCADE_RUN_STATUS_IDLE', '', '', 0, 0, \(sqlStr(agTimeStr(120))));",
  "INSERT INTO conversation_summaries VALUES ('ag-arch', 'Archived chat', '', '', \(sqlStr(agTimeStr(10))), '[\"file:///work/vigil\"]', 'CASCADE_RUN_STATUS_IDLE', '', '', 0, 0, \(sqlStr(agTimeStr(20))));",
])
write("antigravity/annotations/ag-arch.pbtxt", "title:\"Archived chat\" archived: true\n")
write("antigravity/brain/ag-main/.system_generated/logs/transcript.jsonl", [
  js(["step_index": 0, "type": "USER_INPUT", "status": "DONE", "created_at": isoNow(90)]),
  js(["step_index": 1, "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": isoNow(10), "tool_calls": [["name": "invoke_subagent", "args": ["Role": "\"Shader Auditor\""]]]]),
].joined(separator: "\n") + "\n")
write("antigravity/brain/ag-sub/.system_generated/logs/transcript.jsonl", [
  js(["step_index": 0, "type": "USER_INPUT", "status": "DONE", "created_at": isoNow(30)]),
  js(["step_index": 1, "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": isoNow(2), "tool_calls": [["name": "run_command", "args": ["toolSummary": "\"Run vigil check\""]]]]),
].joined(separator: "\n") + "\n")
write("antigravity/brain/ag-sub-done/.system_generated/logs/transcript.jsonl", [
  js(["step_index": 0, "type": "USER_INPUT", "status": "DONE", "created_at": isoNow(50)]),
  js(["step_index": 1, "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": isoNow(5), "content": "Audit done"]),
].joined(separator: "\n") + "\n")
write("antigravity/brain/ag-aged-child/.system_generated/logs/transcript.jsonl", [
  js(["step_index": 0, "type": "USER_INPUT", "status": "DONE", "created_at": isoNow(10)]),
  js(["step_index": 1, "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": isoNow(3), "tool_calls": [["name": "read_file", "args": ["Path": "\"/work/vigil/README.md\""]]]]),
].joined(separator: "\n") + "\n")
write("antigravity/brain/ag-ask/.system_generated/logs/transcript.jsonl", [
  js(["step_index": 0, "type": "USER_INPUT", "status": "DONE", "created_at": isoNow(40)]),
  js(["step_index": 1, "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": isoNow(4), "tool_calls": [["name": "ask_question", "args": ["questions": "[]"]]]]),
].joined(separator: "\n") + "\n")
write("antigravity/brain/ag-done/.system_generated/logs/transcript.jsonl", [
  js(["step_index": 0, "type": "USER_INPUT", "status": "DONE", "created_at": isoNow(120)]),
  js(["step_index": 1, "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": isoNow(60), "content": "All done"]),
].joined(separator: "\n") + "\n")
let agAdapter = AntigravityAdapter(roots: [agDir], keep: 3600, now: { now }, liveProcs: { [Processes.Entry(pid: 800, args: "/Applications/Antigravity.app/Contents/MacOS/Antigravity")] })
let agLive = agAdapter.scan()
let agBy = Dictionary(uniqueKeysWithValues: agLive.map { ($0.id, $0) })
check(agBy["ag-main"]?.state == .waiting && agBy["ag-main"]?.project == "vigil" && agBy["ag-main"]?.open?.url == "antigravity://file/work/vigil", "Antigravity: parent waits for subagent with antigravity:// open target")
check(agBy["ag-sub"]?.parent == "ag-main" && agBy["ag-sub"]?.state == .working && agBy["ag-sub"]?.detail == "Run vigil check", "Antigravity: subagent working with toolSummary detail")
check(agBy["ag-sub-done"]?.name == "Research" && agBy["ag-sub-done"]?.state == .done && (agBy["ag-sub-done"]?.endedAt ?? 0) > now - 30 && (agBy["ag-sub-done"]?.startedAt ?? 0) > now - 120, "Antigravity: finished subagent uses agent_name, ignores 0001-01-01 zero-time, and stays visible")
check(agBy["ag-ghost"] == nil, "Antigravity: empty 0001-01-01 row without transcript is omitted")
check(agBy["ag-aged-parent"]?.state == .waiting && agBy["ag-aged-parent"]?.alive == true && agBy["ag-aged-child"]?.name == "Browser", "Antigravity: aged parent stays waiting while subagent is active")
check(agBy["ag-ask"]?.state == .asking, "Antigravity: ask_question tool maps to asking")
check(agBy["ag-done"]?.state == .done && agBy["ag-done"]?.endedAt != nil && agBy["ag-arch"] == nil, "Antigravity: idle chat is done with endedAt and archived chat is omitted")
let agDead = AntigravityAdapter(roots: [agDir], keep: 3600, now: { now }, liveProcs: { [] }).scan()
check(agDead.allSatisfy { $0.state == .done && $0.endedAt != nil }, "Antigravity: closed app resolves all chats to done")

// Transient SQLite lock preserves previous Antigravity agents instead of emitting []
var lockDB: OpaquePointer?
check(sqlite3_open(agDir.appendingPathComponent("conversation_summaries.db").path, &lockDB) == SQLITE_OK, "SQLite lock test opens DB")
if let lh = lockDB {
  _ = sqlite3_exec(lh, "BEGIN EXCLUSIVE;", nil, nil, nil)
  let transient = agAdapter.scanIfReady()
  check(transient == nil && agAdapter.scan().count == agLive.count, "Antigravity: transient SQLITE_BUSY returns nil from scanIfReady and keeps lastGood")
  _ = sqlite3_exec(lh, "COMMIT;", nil, nil, nil)
  sqlite3_close(lh)
}

// ── System language ──
let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(), stringsDir = project.appendingPathComponent("sdk/strings")
let words = Dictionary(uniqueKeysWithValues: try! fm.contentsOfDirectory(atPath: stringsDir.path).filter { $0.hasSuffix(".json") }.map { ($0.replacingOccurrences(of: ".json", with: ""), try! JSONDecoder().decode([String: String].self, from: Data(contentsOf: stringsDir.appendingPathComponent($0)))) })
func found(_ pattern: String, _ text: String) -> [String] { let r = try! NSRegularExpression(pattern: pattern), n = text as NSString; return r.matches(in: text, range: NSRange(location: 0, length: n.length)).map { n.substring(with: $0.range(at: $0.numberOfRanges - 1)) } }
let code = ["Vigil", "VigilCore"].flatMap { d in try! fm.contentsOfDirectory(atPath: project.appendingPathComponent("Sources/" + d).path).map { try! String(contentsOf: project.appendingPathComponent("Sources/\(d)/\($0)"), encoding: .utf8) } }.joined()
let used = found(#"\btr\("((?:[^"\\]|\\.)*)""#, code.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")).compactMap { try? JSONDecoder().decode(String.self, from: Data("\"\($0)\"".utf8)) }
let missing = Set(used).subtracting(words["ru"]!.keys); missing.forEach { print("   missing in ru.json:", $0) }
check(used.count > 60 && missing.isEmpty, "every string has a Russian translation")
check(code.range(of: "\\p{Cyrillic}", options: .regularExpression) == nil, "the code itself is in English")
let common = Set(words["de"]!.keys); check(words.count == 12 && words.allSatisfy { $0.key == "ru" ? common.isSubset(of: $0.value.keys) : Set($0.value.keys) == common }, "the same screen and menu labels are translated in all languages")
check(words.values.allSatisfy { $0.allSatisfy { found(#"\{\d\}|%[.\d]*[a-z@]"#, $0.key).sorted() == found(#"\{\d\}|%[.\d]*[a-z@]"#, $0.value).sorted() } }, "placeholders in translations are intact")
check(tr("{0} is already taken", "⌃⌥L") == "⌃⌥L is already taken", "placeholder in a label")

print(failed == 0 ? "\nAll passed" : "\nFailed: \(failed)"); exit(failed == 0 ? 0 : 1)
