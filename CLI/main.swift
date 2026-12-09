import AppKit
import Foundation

let usage = """
Usage:
  lingminder create [--kind reminder|task] [--title TEXT] (--in MINUTES | --at HH:mm)
  lingminder list [--scope active|history|all] [--kind reminder|task] [--limit N] [--offset N]
  lingminder get ID
  lingminder extend ID --by MINUTES
  lingminder snooze ID --in MINUTES
  lingminder complete ID
  lingminder cancel ID
  lingminder --help | --version
"""

func invalid(_ message: String) -> CLIFailure { CLIFailure(.invalidArguments, message) }

func options(_ input: ArraySlice<String>, allowing names: Set<String>) throws -> [String: String] {
    var args = input
    var result: [String: String] = [:]
    while let flag = args.popFirst() {
        guard names.contains(flag), result[flag] == nil, let value = args.popFirst() else {
            throw invalid("Unexpected, repeated, or incomplete option: \(flag).")
        }
        result[flag] = value
    }
    return result
}

func kind(_ value: String?) throws -> ItemKind? {
    guard let value else { return nil }
    guard let kind = ItemKind(rawValue: value) else { throw invalid("--kind must be reminder or task.") }
    return kind
}

func minutes(_ value: String?) throws -> Double {
    guard let value, let minutes = Double(value), minutes.isFinite, (1...999).contains(minutes) else {
        throw invalid("Minutes must be a number from 1 to 999.")
    }
    return minutes
}

func parse(_ args: [String]) throws -> CLICommand {
    switch args.first {
    case "create":
        let flags = try options(args.dropFirst(), allowing: ["--kind", "--title", "--in", "--at"])
        let time: String
        switch (flags["--in"], flags["--at"]) {
        case (let value?, nil): time = String(try minutes(value))
        case (nil, let clock?):
            guard clock.range(of: #"^([01][0-9]|2[0-3]):[0-5][0-9]$"#, options: .regularExpression) != nil, clock.utf8.count == 5 else {
                throw invalid("--at requires a 24-hour HH:mm time.")
            }
            time = clock
        default: throw invalid("Pass exactly one of --in and --at.")
        }
        return .create(kind: try kind(flags["--kind"]) ?? .reminder, title: flags["--title"] ?? "", time: time)
    case "list":
        let flags = try options(args.dropFirst(), allowing: ["--scope", "--kind", "--limit", "--offset"])
        guard let scope = CLIScope(rawValue: flags["--scope"] ?? "active"),
              let limit = Int(flags["--limit"] ?? "50"), (1...200).contains(limit),
              let offset = Int(flags["--offset"] ?? "0"), offset >= 0 else {
            throw invalid("Invalid scope, limit, or offset.")
        }
        return .list(scope: scope, kind: try kind(flags["--kind"]), limit: limit, offset: offset)
    case "get", "extend", "snooze", "complete", "cancel":
        guard args.count >= 2, let id = UUID(uuidString: args[1]) else { throw invalid("A valid item UUID is required.") }
        if args[0] == "extend" {
            return .extend(id, try minutes(options(args.dropFirst(2), allowing: ["--by"])["--by"]))
        }
        if args[0] == "snooze" {
            return .snooze(id, try minutes(options(args.dropFirst(2), allowing: ["--in"])["--in"]))
        }
        guard args.count == 2 else { throw invalid("This command takes only an item UUID.") }
        if args[0] == "complete" { return .complete(id) }
        if args[0] == "cancel" { return .cancel(id) }
        return .get(id)
    default: throw invalid("Unknown or missing command. Run lingminder --help.")
    }
}

func appBundle() throws -> Bundle {
    let executable = Bundle.main.executableURL?.resolvingSymlinksInPath()
    if let url = executable?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(),
       url.pathExtension == "app", let app = Bundle(url: url), app.bundleIdentifier != nil { return app }
    // For an auxiliary Mach-O, Foundation may report the enclosing app as main.
    if Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil { return .main }
    throw CLIFailure(.appUnavailable, "Run the CLI inside the LingMinder app bundle or through a symlink to it.")
}

func connect(_ endpoint: CLIEndpoint, app: Bundle) throws -> Int32 {
    if let fd = try? endpoint.connect() { return fd }
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    config.promptsUserIfNeeded = false
    config.addsToRecentItems = false
    config.allowsRunningApplicationSubstitution = false
    config.arguments = ["--cli-launched"]
    if app.object(forInfoDictionaryKey: "LingMinderTestProfile") as? String == "ui024" {
        config.environment = ProcessInfo.processInfo.environment.filter {
            $0.key == "LINGMINDER_DATA" || $0.key == "LINGMINDER_PREFERENCES_SUITE"
        }
    }
    NSWorkspace.shared.openApplication(at: app.bundleURL, configuration: config, completionHandler: nil)
    let deadline = ProcessInfo.processInfo.systemUptime + 10
    repeat {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        if let fd = try? endpoint.connect() { return fd }
    } while ProcessInfo.processInfo.systemUptime < deadline
    throw CLIFailure(.appUnavailable, "LingMinder did not become available. Open the matching app in your macOS session.")
}

func writeLine(_ data: Data, to output: FileHandle) throws {
    var line = data
    line.append(10)
    try output.write(contentsOf: line)
}

func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    if args == ["--help"] { print(usage); return }
    if args == ["--version"] {
        print(try appBundle().object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")
        return
    }
    let request = try JSONEncoder().encode(CLIRequest(command: parse(args)))
    guard request.count <= CLIStream.requestLimit else { throw invalid("Request is too large.") }
    let app = try appBundle()
    let endpoint = try CLIEndpoint(bundleID: app.bundleIdentifier!)
    let fd = try connect(endpoint, app: app)
    defer { close(fd) }
    let response: Data
    let decoded: CLIResponse
    do {
        try CLIStream.write(request, to: fd, timeout: 2)
        response = try CLIStream.read(fd, limit: CLIStream.responseLimit, timeout: 6)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoded = try decoder.decode(CLIResponse.self, from: response)
    } catch {
        throw CLIFailure(.unknownOutcome, "A valid reply was not received. Check the current state before repeating the operation.")
    }
    guard decoded.apiVersion == CLIRequest.version else {
        throw CLIFailure(.protocolMismatch, "The app and CLI use different protocol versions.")
    }
    if let failure = decoded.error { throw failure }
    try writeLine(response, to: .standardOutput)
}

do { try run() }
catch {
    let failure = error as? CLIFailure ?? CLIFailure(.appUnavailable, error.localizedDescription)
    if let json = try? CLIResponse.json(CLIResponse(error: failure)) { try? writeLine(json, to: .standardError) }
    exit(failure.exitCode)
}
