import Foundation

extension CLICommand {
    func run(on model: AppModel) throws -> CLIResponse {
        func item(_ id: UUID) throws -> ReminderItem {
            guard let item = try model.core.item(id) else {
                throw CLIFailure(.notFound, "No reminder or task has this ID.")
            }
            return item
        }
        func requireActive(_ id: UUID) throws {
            guard try item(id).isActive else { throw CLIFailure(.invalidState, "This item has already ended.") }
        }
        switch self {
        case let .create(kind, title, time):
            return CLIResponse(item: CLIItem(try model.createItem(kind: kind, title: title, text: time)))
        case let .list(scope, kind, limit, offset):
            guard (1...200).contains(limit), offset >= 0 else {
                throw CLIFailure(.invalidArguments, "Invalid list limit or offset.")
            }
            let matching = try model.core.repository.page(active: scope == .all ? nil : scope == .active,
                                                          kind: kind, limit: limit + 1, offset: offset)
            return CLIResponse(items: matching.prefix(limit).map(CLIItem.init),
                               nextOffset: matching.count > limit ? offset + limit : nil)
        case .get(let id):
            return CLIResponse(item: CLIItem(try item(id)))
        case .extend(let id, let minutes):
            try requireActive(id)
            return CLIResponse(item: CLIItem(try model.reschedule(id, minutes: minutes, snooze: false)))
        case .snooze(let id, let minutes):
            guard try item(id).state == .due else {
                throw CLIFailure(.invalidState, "Only due items can be snoozed.")
            }
            return CLIResponse(item: CLIItem(try model.reschedule(id, minutes: minutes, snooze: true)))
        case .complete(let id), .cancel(let id):
            try requireActive(id)
            let cancelled: Bool
            if case .cancel = self { cancelled = true } else { cancelled = false }
            return CLIResponse(item: CLIItem(try model.finishItem(id, cancelled: cancelled)))
        }
    }
}
