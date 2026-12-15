import AppKit
import BuoyCore
import os

/// Carries out `buoy://` links from agents. Each valid command goes through the same
/// store methods the UI uses, so Buoy stays the only writer to its database and the
/// window updates as if you'd done it yourself. Anything invalid changes nothing and
/// is logged:
///
///     log stream --predicate 'subsystem == "app.buoy.Buoy"'
@MainActor
enum AgentLinkHandler {
    static let log = Logger(subsystem: "app.buoy.Buoy", category: "url")

    static func handle(_ url: URL, store: AppStore) {
        // Never log the key.
        let shown = redacted(url)
        guard store.storage != nil else {
            log.error("Ignored \(shown, privacy: .public): Buoy couldn't open its data")
            return
        }
        // Who sent it decides what it may do: only a trusted key, in Shared or External mode,
        // moves cards beyond the User only rules. Everyone else gets exactly the old rules.
        let caller = store.caller(forKey: AgentLink.presentedKey(url))
        let rules = Rules(mode: store.boardControl, controls: caller?.controlsBoard(in: store.boardControl) ?? false)
        let action = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.host ?? "").lowercased()
        switch AgentLink.parse(url, today: store.today, controlsBoard: rules.controls) {
        case .failure(let error):
            let error = rules.explainParse(error, action: action)
            log.error("Ignored \(shown, privacy: .public): \(error.description, privacy: .public)")
            // Only links with a real key reach the activity log, so a web page can't flood it.
            if let caller {
                store.logActivity(actor: caller.name, card: nil, action: action, outcome: "refused",
                                  detail: "Ignored \(shown): \(error.description)")
            }
        case .success(let link):
            guard let caller else {
                log.error("Ignored \(shown, privacy: .public): \(AgentLinkError.wrongKey.description, privacy: .public)")
                return
            }
            var card: BuoyTask?
            switch perform(link.command, store: store, rules: rules, card: &card) {
            case .success(let message):
                log.notice("\(message, privacy: .public)")
                store.logActivity(actor: caller.name, card: card.flatMap { store.task($0.id) ?? $0 },
                                  action: action, outcome: "ok", detail: message)
            case .failure(let error):
                log.error("Ignored \(shown, privacy: .public): \(error.description, privacy: .public)")
                store.logActivity(actor: caller.name, card: card, action: action, outcome: "refused",
                                  detail: "Ignored \(shown): \(error.description)")
            }
        }
    }

    /// The board mode, and whether this link's key may move cards beyond the User only rules.
    struct Rules {
        let mode: BoardControl
        let controls: Bool

        static let hint = "this key can't control Delegated columns (Settings ▸ Agent)"

        /// A board-rule refusal. In User only mode it reads exactly as it always has; in
        /// Shared or External mode it also says why this key was held to those rules.
        func refuse(_ error: AgentLinkError) -> AgentLinkError {
            guard mode != .user, !controls else { return error }
            return .rejected("\(error.description); \(Self.hint)")
        }

        /// Parse errors that only a trusted key would have avoided get the same note.
        func explainParse(_ error: AgentLinkError, action: String) -> AgentLinkError {
            switch error {
            case .unknownParameter("column") where action == "add": refuse(error)
            case .invalid("column", let why) where why.hasPrefix("done "): refuse(error)
            default: error
            }
        }
    }

    /// A card by Buoy id, or by the id another system gave it.
    private static func resolve(_ ref: AgentRef, _ store: AppStore) -> Result<BuoyTask, AgentLinkError> {
        switch ref {
        case .id(let id):
            guard let task = store.task(id) else { return .failure(.notFound(id)) }
            return .success(task)
        case .external(let externalID, let source):
            let found = store.cards(externalID: externalID, source: source)
            switch found.count {
            case 0: return .failure(.notFoundExternal(externalID, source: source))
            case 1: return .success(found[0])
            default:
                let list = found.map { "“\($0.externalSource)” [\($0.id.uuidString)]" }.joined(separator: "; ")
                return .failure(.rejected("\(found.count) cards have external_id “\(externalID)”: \(list); add external_source to pick one"))
            }
        }
    }

    private static func externalLabel(_ id: String, _ source: String) -> String {
        "external_id “\(id)”\(source.isEmpty ? "" : " from “\(source)”")"
    }

    private static func perform(_ command: AgentCommand, store: AppStore, rules: Rules,
                                card: inout BuoyTask?) -> Result<String, AgentLinkError> {
        switch command {
        case .add(let fields, let requestedID):
            var id = requestedID ?? UUID()
            var restored = false
            if !fields.externalID.isEmpty {
                // Recreated while in the trash: the same card comes back, not a duplicate.
                if let trashed = store.deletedTasks.first(where: {
                    $0.externalSource == fields.externalSource && $0.externalID == fields.externalID
                }) {
                    store.purgeTrashed(trashed.id)
                    id = trashed.id
                    restored = true
                } else if let owner = store.externalOwner(source: fields.externalSource, id: fields.externalID) {
                    card = owner
                    return .failure(.rejected("\(externalLabel(fields.externalID, fields.externalSource)) is already used by “\(owner.title)” [\(owner.id.uuidString)]; use update"))
                }
            }
            if !restored && (store.task(id) != nil || store.deletedTasks.contains(where: { $0.id == id })) {
                return .failure(.rejected("id \(id.uuidString) is already used"))
            }
            // "every monday" with no dates starts on the first Monday, as in quick entry.
            let showOn = fields.showOn ?? (fields.dueOn == nil ? fields.repeats?.firstDay : nil)
            let entry = ParsedEntry(title: fields.title, showOn: showOn, dueOn: fields.dueOn,
                                    leadDays: fields.leadDays, tags: fields.tags, recurrence: fields.repeats?.rule,
                                    later: fields.later)
            // Projects skip the review strip: Todo is where you look them over anyway.
            let review = store.reviewAgentTasks && fields.kind == .task
            guard var task = store.add(entry, notes: fields.notes, id: id, source: .agent, pendingReview: review,
                                       kind: fields.kind, column: fields.column ?? .shaping, position: .top,
                                       effortHours: fields.effortHours, externalSource: fields.externalSource,
                                       externalID: fields.externalID, externalURL: fields.externalURL) else {
                return .failure(.rejected("couldn't add the \(fields.kind.rawValue)"))
            }
            if fields.done {
                store.complete([task.id], undoManager: nil)
                task = store.task(task.id) ?? task
            }
            card = task
            let what = task.isProject ? "project" : "task"
            let outcome = review ? "waiting for review in Today"
                : task.isCompleted ? "in Done"
                : task.isProject ? "on the board in \(task.boardColumn.title)" : store.placementSummary(for: task)
            if restored {
                return .success("Restored \(what) “\(task.title)” [\(task.id.uuidString)] from the trash (\(externalLabel(task.externalID, task.externalSource))): \(outcome)")
            }
            return .success("Added \(what) “\(task.title)” [\(task.id.uuidString)]: \(outcome)")

        case .complete(let target, let result):
            let task: BuoyTask
            switch target {
            case .id(let id):
                guard let found = store.task(id) else { return .failure(.notFound(id)) }
                task = found
            case .titleMatch(let title):
                // Only tasks in your lists: ones waiting for review don't count.
                switch AgentLink.resolve(titleMatch: title, in: store.tasks.filter { !$0.pendingReview }) {
                case .success(let found): task = found
                case .failure(let error): return .failure(error)
                }
            }
            guard !task.isCompleted else { return .failure(.rejected("“\(task.title)” is already complete")) }
            guard !task.pendingReview else { return .failure(.rejected("“\(task.title)” is waiting for review; accept it first")) }
            // Finished projects go to Ready for review; only you move them to Done.
            if task.isProject {
                return .failure(.rejected("“\(task.title)” is a project: hand it in with update column=review and a result; only the user moves it to Done"))
            }
            if result != nil { return .failure(.invalid("result", "only for projects")) }
            store.complete([task.id], undoManager: nil)
            return .success("Completed “\(task.title)” [\(task.id.uuidString)]")

        case .snooze(let id, let until):
            guard let task = store.task(id) else { return .failure(.notFound(id)) }
            guard !task.isCompleted else { return .failure(.rejected("“\(task.title)” is complete")) }
            guard !task.pendingReview else { return .failure(.rejected("“\(task.title)” is waiting for review; accept it first")) }
            store.snooze([id], .until(until), undoManager: nil)
            return .success("Snoozed “\(task.title)” [\(id.uuidString)] until \(until.iso)")

        case .update(let ref, let changes):
            let task: BuoyTask
            switch resolve(ref, store) {
            case .success(let found): task = found
            case .failure(let error): return .failure(error)
            }
            card = task
            let id = task.id
            var edited = changes.applied(to: task, today: store.today)
            if edited.leadDays > 0 && edited.dueOn == nil {
                return .failure(.invalid("lead_days", "the task has no due date"))
            }
            if !edited.isProject {
                if changes.column != nil || changes.done { return .failure(.invalid("column", "only for projects")) }
                if changes.status != nil { return .failure(.invalid("status", "only for projects")) }
                if changes.result != nil { return .failure(.invalid("result", "only for projects")) }
                if changes.description != nil { return .failure(.invalid("description", "only for projects")) }
                if changes.expectations != nil { return .failure(.invalid("expectations", "only for projects")) }
                for (name, value) in [("external_source", changes.externalSource), ("external_id", changes.externalID),
                                      ("external_url", changes.externalURL)] where value != nil {
                    return .failure(.invalid(name, "only for projects"))
                }
            }
            if changes.externalSource != nil || changes.externalID != nil,
               let owner = store.externalOwner(source: edited.externalSource, id: edited.externalID, excluding: id) {
                return .failure(.rejected("\(externalLabel(edited.externalID, edited.externalSource)) is already used by “\(owner.title)” [\(owner.id.uuidString)]"))
            }
            var moved = false
            if !task.isProject && edited.isProject {
                // A task becoming a project starts in Todo, like any new one (or, from a key
                // that controls the board, wherever the link says).
                let column = rules.controls ? (changes.column ?? .shaping) : .shaping
                if !rules.controls, let wanted = changes.column, wanted != .shaping {
                    return .failure(rules.refuse(.rejected("a new project starts in Todo; only you move it to Ready")))
                }
                edited.boardColumn = column
                edited.boardPosition = store.boardPosition(column, .top, excluding: id)
            } else if rules.controls, task.isProject, changes.column != nil || changes.done {
                // Shared or External, trusted key: any column, Done included; status and result optional.
                if let column = changes.column, column != task.boardColumn || task.isCompleted {
                    if task.isCompleted { edited.completion = nil }   // out of Done, like dragging it
                    edited.boardPosition = store.boardPosition(column, .top, excluding: id)
                    if [.shaping, .blocked].contains(task.boardColumn) && changes.status == nil { edited.status = "" }
                    if column == .review && changes.status == nil { edited.status = "" }
                    moved = true
                }
            } else if var column = changes.column, task.isProject, column != task.boardColumn {
                // Sending a card back to Todo meant "blocked" before there was a Blocked column.
                if column == .shaping { column = .blocked; edited.boardColumn = .blocked }
                // You decide what's ready; the agent only works what you've handed it.
                if task.isCompleted { return .failure(rules.refuse(.rejected("“\(task.title)” is done; it isn't on the board"))) }
                if task.boardColumn == .shaping || task.boardColumn == .blocked {
                    return .failure(rules.refuse(.rejected("“\(task.title)” is in \(task.boardColumn.title); only you move it to Ready")))
                }
                // Blocked: back to the user, saying what's needed. Ready would loop.
                if column == .blocked && (changes.status ?? "").isEmpty {
                    return .failure(rules.refuse(.missing("status: say what you need when moving a card to Blocked")))
                }
                if task.boardColumn == .review {
                    return .failure(rules.refuse(.rejected("“\(task.title)” is waiting for the user's review; only they move it on")))
                }
                if column == .review && edited.result.isEmpty {
                    return .failure(rules.refuse(.missing("result: say what you delivered when moving to review")))
                }
                // Handed in: the result says it all now, so last progress line goes.
                if column == .review && changes.status == nil { edited.status = "" }
                edited.boardPosition = store.boardPosition(column, .top, excluding: id)
            }
            store.update(edited)
            let finishing = changes.done && rules.controls && edited.isProject
            if finishing && !(store.task(id)?.isCompleted ?? true) { store.complete([id], undoManager: nil) }
            if !finishing && edited.isProject && edited.boardColumn == .review
                && (task.boardColumn != .review || task.isCompleted) {
                store.onHandedIn?(edited)
            }
            let now = store.task(id) ?? edited
            card = now
            let message = "Updated \(now.isProject ? "project" : "task") “\(now.title)” [\(id.uuidString)]"
            if finishing { return .success(message + ": now in Done") }
            if moved { return .success(message + ": now in \(now.boardColumn.title)") }
            return .success(message)

        case .suggest(let id, let move, let reason):
            guard let task = store.task(id) else { return .failure(.notFound(id)) }
            guard let move else {
                guard task.openSuggestion != nil else { return .success("No suggestion to withdraw for “\(task.title)”") }
                store.setSuggestion(id, nil)
                return .success("Withdrew the suggestion for “\(task.title)” [\(id.uuidString)]")
            }
            if task.isProject { return .failure(.rejected("“\(task.title)” is a project; suggestions are for tasks")) }
            if task.isCompleted { return .failure(.rejected("“\(task.title)” is complete")) }
            if task.pendingReview { return .failure(.rejected("“\(task.title)” is waiting for review; accept it first")) }
            if move == .later && task.later { return .failure(.rejected("“\(task.title)” is already in Later")) }
            store.setSuggestion(id, Suggestion(move: move, reason: reason))
            return .success("Suggested \(move.summary) for “\(task.title)” [\(id.uuidString)]")

        case .reorder(.tasks, let ids):
            // Any open tasks (and dated projects); Today shows the ones that are due in this order.
            for id in ids {
                guard let item = store.task(id) else { return .failure(.notFound(id)) }
                if item.isCompleted || item.pendingReview {
                    return .failure(.rejected("“\(item.title)” is \(item.isCompleted ? "complete" : "waiting for review")"))
                }
            }
            store.reorder(.tasks, ids)
            return .success("Ordered \(ids.count) tasks: \(ids.compactMap { store.task($0)?.title }.joined(separator: " · "))")

        case .reorder(.ready, let ids):
            // The whole column, whatever you're searching for on screen.
            let current = Board.column(.ready, of: store.tasks).map(\.id)
            let missing = current.filter { !ids.contains($0) }
            let extra = ids.filter { !current.contains($0) }
            guard missing.isEmpty, extra.isEmpty else {
                var why = ["ids must list each of the \(current.count) projects in Ready exactly once"]
                if !missing.isEmpty { why.append("missing \(missing.map(\.uuidString).joined(separator: ", "))") }
                if !extra.isEmpty { why.append("not in Ready: \(extra.map(\.uuidString).joined(separator: ", "))") }
                return .failure(.rejected(why.joined(separator: "; ")))
            }
            guard ids != current else { return .success("Ready is already in that order") }
            store.reorder(.ready, ids)
            return .success("Reordered Ready: \(ids.compactMap { store.task($0)?.title }.joined(separator: " · "))")

        case .delete(.id(let id)):
            card = store.task(id)
            guard let what = store.agentDelete(id) else { return .failure(.notFound(id)) }
            return .success("Deleted \(what) [\(id.uuidString)]; restorable for 30 days in Settings ▸ Agent")

        case .delete(let ref):
            let task: BuoyTask
            switch resolve(ref, store) {
            case .success(let found): task = found
            case .failure(let error): return .failure(error)
            }
            card = task
            guard let what = store.agentDelete(task.id) else { return .failure(.notFound(task.id)) }
            return .success("Deleted \(what) [\(task.id.uuidString)]; restorable for 30 days in Settings ▸ Agent")

        case .note(let text):
            guard let note = store.addNote(text, source: .agent) else { return .failure(.missing("text")) }
            return .success("Saved a note [\(note.id.uuidString)]")
        }
    }

    /// The link with its key replaced, for logs.
    private static func redacted(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "a buoy:// link" }
        parts.queryItems = parts.queryItems?.map { $0.name == "key" ? URLQueryItem(name: "key", value: "•••") : $0 }
        return parts.string ?? "a buoy:// link"
    }
}
