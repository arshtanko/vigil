import Foundation
@testable import VigilCore

var failed = 0
setenv("VIGIL_LANG", "en", 1) // English messages on any computer
func check(_ ok: Bool, _ what: String) { print(ok ? "✓" : "✗", what); if !ok { failed += 1 } }
let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent("vigil-tests-\(UUID().uuidString)"); defer { try? fm.removeItem(at: tmp) }
func write(_ path: String, _ text: String, age: Double = 0) { let u = tmp.appendingPathComponent(path); try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! text.write(to: u, atomically: true, encoding: .utf8); try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: u.path) }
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
write("user/config.json", "{ broken"); check((try? Config.set("visual", "x", in: cfg)) == nil && (try! String(contentsOf: cfg, encoding: .utf8)) == "{ broken", "a broken settings file is not overwritten")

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
