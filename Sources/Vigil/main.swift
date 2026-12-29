import Foundation

let args = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn") }
if args.isEmpty { App.run() } else { CLI(args).run() }
