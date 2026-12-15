import CryptoKit
import Security
import Foundation

/// A named key for one integration ("Kanban sync"). Only a hash is stored, so an agent that
/// can read Buoy's database can't read the key; it's shown once, when you make it. Your
/// original key (Settings ▸ Agent ▸ Link key) stays as it was and is called "Default".
public struct AgentKey: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var hash: String
    /// In Shared or External mode, links with this key may move cards to any column.
    public var canControlBoard: Bool
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, hash: String, canControlBoard: Bool = false, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.hash = hash
        self.canControlBoard = canControlBoard
        self.createdAt = createdAt
    }

    public static func hash(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 32 random hex characters, like the Default key.
    public static func newSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// The key a link carries, matched against the Default key and the named keys.
    /// Constant-time on the compared bytes. nil: no match.
    public static func match(_ presented: String, defaultKey: String, named: [AgentKey]) -> AgentCaller? {
        guard !presented.isEmpty else { return nil }
        if constantTimeEqual(presented, defaultKey) { return AgentCaller(name: "Default", canControlBoard: false) }
        let hashed = hash(presented)
        for key in named where constantTimeEqual(hashed, key.hash) {
            return AgentCaller(name: key.name, canControlBoard: key.canControlBoard)
        }
        return nil
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count, !y.isEmpty else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// Who sent a link: the key's name and what it's trusted with.
public struct AgentCaller: Equatable, Sendable {
    public var name: String
    public var canControlBoard: Bool

    public init(name: String, canControlBoard: Bool) {
        self.name = name
        self.canControlBoard = canControlBoard
    }

    /// May this caller move cards beyond the User only rules, under `mode`?
    public func controlsBoard(in mode: BoardControl) -> Bool { mode != .user && canControlBoard }
}

/// One line of the activity log: a link Buoy carried out or refused, or a Delegated card
/// you deleted.
public struct ActivityEntry: Identifiable, Equatable, Sendable {
    public var id: Int64
    public var at: Date
    /// The key's name, "unknown key", or "you".
    public var actor: String
    /// The card's external_source, if it has one.
    public var source: String
    public var taskID: UUID?
    public var externalID: String
    /// The link's action (add, update, delete…), or "deleted" for your own deletes.
    public var action: String
    /// "ok" or "refused".
    public var outcome: String
    public var detail: String
}

extension TaskRepository {
    // MARK: Agent keys

    public func loadAgentKeys() throws -> [AgentKey] {
        try db.query("SELECT * FROM agent_keys ORDER BY created_at").compactMap { row in
            guard let id = row.uuid("id") else { return nil }
            return AgentKey(id: id, name: row.string("name") ?? "", hash: row.string("key_hash") ?? "",
                            canControlBoard: (row.int("can_control_board") ?? 0) != 0,
                            createdAt: row.date("created_at") ?? Date())
        }
    }

    public func saveAgentKey(_ key: AgentKey) throws {
        try db.run("""
            INSERT INTO agent_keys (id, name, key_hash, can_control_board, created_at) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET name = excluded.name, can_control_board = excluded.can_control_board
            """, key.id, key.name, key.hash, key.canControlBoard ? 1 : 0, key.createdAt)
    }

    public func deleteAgentKey(_ id: UUID) throws {
        try db.run("DELETE FROM agent_keys WHERE id = ?", id)
    }

    // MARK: Activity

    public func logActivity(actor: String, source: String = "", taskID: UUID? = nil, externalID: String = "",
                            action: String, outcome: String, detail: String, at: Date = Date()) throws {
        try db.run("""
            INSERT INTO activity (at, actor, source, task_id, external_id, action, outcome, detail)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """, at, actor, source, taskID, externalID, action, outcome, detail)
    }

    /// Most recent first.
    public func loadActivity(limit: Int = 200) throws -> [ActivityEntry] {
        try db.query("SELECT * FROM activity ORDER BY id DESC LIMIT ?", limit).map { row in
            ActivityEntry(id: Int64(row.int("id") ?? 0), at: row.date("at") ?? Date(), actor: row.string("actor") ?? "",
                          source: row.string("source") ?? "", taskID: row.uuid("task_id"),
                          externalID: row.string("external_id") ?? "", action: row.string("action") ?? "",
                          outcome: row.string("outcome") ?? "", detail: row.string("detail") ?? "")
        }
    }

    /// Keeps 90 days.
    public func purgeActivity(before cutoff: Date) throws {
        try db.run("DELETE FROM activity WHERE at < ?", cutoff)
    }
}
