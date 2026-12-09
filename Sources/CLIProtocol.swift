import Foundation

enum CLIScope: String, Codable { case active, history, all }

enum CLICommand: Codable {
    case create(kind: ItemKind, title: String, time: String)
    case list(scope: CLIScope, kind: ItemKind?, limit: Int, offset: Int)
    case get(UUID)
    case extend(UUID, Double)
    case snooze(UUID, Double)
    case complete(UUID)
    case cancel(UUID)
}

struct CLIRequest: Codable {
    static let version = 1
    var apiVersion = Self.version
    let command: CLICommand
}

struct CLIItem: Codable {
    let id: UUID
    let kind: ItemKind
    let title: String
    let state: ItemState
    let createdAt: Date
    let deadline: Date
    let durationSeconds: Double
    let completedAt: Date?

    init(_ item: ReminderItem) {
        id = item.id; kind = item.kind; title = item.title; state = item.state
        createdAt = item.createdAt; deadline = item.deadline
        durationSeconds = item.duration; completedAt = item.completedAt
    }
}

struct CLIFailure: Codable, Error {
    enum Code: String, Codable {
        case invalidArguments = "invalid_arguments"
        case notFound = "not_found"
        case invalidState = "invalid_state"
        case appUnavailable = "app_unavailable"
        case protocolMismatch = "protocol_mismatch"
        case storageError = "storage_error"
        case unknownOutcome = "unknown_outcome"
    }

    let code: Code
    let message: String
    init(_ code: Code, _ message: String) { self.code = code; self.message = message }

    var exitCode: Int32 {
        switch code {
        case .invalidArguments: return 2
        case .notFound, .invalidState: return 3
        case .appUnavailable, .protocolMismatch: return 4
        case .unknownOutcome: return 5
        case .storageError: return 1
        }
    }
}

struct CLIResponse: Codable {
    var apiVersion = CLIRequest.version
    var item: CLIItem?
    var items: [CLIItem]?
    var nextOffset: Int?
    var error: CLIFailure?

    static func json(_ response: Self) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(response)
    }
}
