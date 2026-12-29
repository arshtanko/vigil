import Foundation

/// States shared by all agents. Visuals know only these seven.
public enum AgentState: String, Codable, CaseIterable, Sendable {
  case queued    // created, not started yet
  case thinking  // model is thinking or writing
  case working   // runs a tool
  case waiting   // waits for its subagents or a background process
  case asking    // waits for a person
  case error     // stopped because of an error
  case done      // finished the turn
}

/// How to get to an agent's chat. One of three fields is filled in.
public struct OpenTarget: Codable, Equatable, Sendable {
  public var url: String?      // a link the system will open
  public var pid: Int32?       // a process in a terminal: we'll show its tab
  public var run: [String]?    // a command to run in a new terminal window
  public var cwd: String?      // folder for run

  public init(url: String? = nil, pid: Int32? = nil, run: [String]? = nil, cwd: String? = nil) {
    self.url = url; self.pid = pid; self.run = run; self.cwd = cwd
  }
}

/// One agent. Sent by the adapter in exactly this form.
public struct Agent: Codable, Equatable, Sendable {
  public var id: String
  public var parent: String?
  public var fork: String?        // the chat this one forked from: independent, not a subagent
  public var name: String
  public var state: AgentState
  public var detail: String?      // what it is busy with right now
  public var project: String?
  public var startedAt: Double?   // Unix seconds
  public var endedAt: Double?     // when it finished: the fade is counted from here
  public var alive: Bool?         // the chat is still open
  public var open: OpenTarget?

  public init(id: String, parent: String? = nil, fork: String? = nil, name: String, state: AgentState, detail: String? = nil, project: String? = nil,
              startedAt: Double? = nil, endedAt: Double? = nil, alive: Bool? = nil, open: OpenTarget? = nil) {
    self.id = id; self.parent = parent; self.fork = fork; self.name = name; self.state = state; self.detail = detail; self.project = project
    self.startedAt = startedAt; self.endedAt = endedAt; self.alive = alive; self.open = open
  }
}
