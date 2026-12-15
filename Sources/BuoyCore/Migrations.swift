import Foundation

/// Explicit, append-only schema migrations tracked with `PRAGMA user_version`.
///
/// Rules for adding a migration:
/// - Never edit or reorder a migration that has shipped. Append a new one.
/// - Never drop user data. Prefer `ALTER TABLE … ADD COLUMN` or copy-then-rename.
/// - Each migration runs in a transaction; a failure leaves the database untouched.
public enum Migrations {
    public struct Migration {
        public let version: Int
        public let name: String
        public let sql: String
    }

    public static let all: [Migration] = [
        Migration(version: 1, name: "Initial schema", sql: """
            CREATE TABLE recurrence_rules (
                id          TEXT PRIMARY KEY,
                unit        TEXT NOT NULL CHECK (unit IN ('day', 'week', 'month', 'year')),
                interval    INTEGER NOT NULL CHECK (interval >= 1),
                mode        TEXT NOT NULL CHECK (mode IN ('schedule', 'completion')),
                anchor_on   TEXT,
                created_at  REAL NOT NULL
            );

            CREATE TABLE tasks (
                id                  TEXT PRIMARY KEY,
                title               TEXT NOT NULL,
                notes               TEXT NOT NULL DEFAULT '',
                show_on             TEXT,
                due_on              TEXT,
                lead_days           INTEGER NOT NULL DEFAULT 0,
                snoozed_until       REAL,
                surfaced_at         REAL,
                recurrence_rule_id  TEXT REFERENCES recurrence_rules(id) ON DELETE SET NULL,
                created_at          REAL NOT NULL,
                updated_at          REAL NOT NULL
            );

            CREATE TABLE tags (
                id          TEXT PRIMARY KEY,
                name        TEXT NOT NULL UNIQUE COLLATE NOCASE,
                created_at  REAL NOT NULL
            );

            CREATE TABLE task_tags (
                task_id  TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
                tag_id   TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
                PRIMARY KEY (task_id, tag_id)
            );
            CREATE INDEX task_tags_tag ON task_tags(tag_id);

            -- A task is complete exactly when it has a completion row.
            CREATE TABLE completions (
                id            TEXT PRIMARY KEY,
                task_id       TEXT NOT NULL UNIQUE REFERENCES tasks(id) ON DELETE CASCADE,
                completed_at  REAL NOT NULL,
                next_task_id  TEXT REFERENCES tasks(id) ON DELETE SET NULL
            );
            CREATE INDEX completions_completed_at ON completions(completed_at);

            CREATE TABLE settings (
                key    TEXT PRIMARY KEY,
                value  TEXT NOT NULL
            );
            """),
        Migration(version: 2, name: "Recurrence patterns (weekdays, Nth weekday, last day)", sql: """
            ALTER TABLE recurrence_rules ADD COLUMN weekdays TEXT;
            ALTER TABLE recurrence_rules ADD COLUMN month_ordinal INTEGER;
            ALTER TABLE recurrence_rules ADD COLUMN month_weekday INTEGER;
            """),
        // Only adds a table: removing it (and setting user_version back to 2)
        // returns the database to exactly what Buoy before Notes expects.
        Migration(version: 3, name: "Notes", sql: """
            CREATE TABLE notes (
                id           TEXT PRIMARY KEY,
                text         TEXT NOT NULL DEFAULT '',
                created_at   REAL NOT NULL,
                updated_at   REAL NOT NULL,
                archived_at  REAL
            );
            CREATE INDEX notes_created_at ON notes(created_at);
            """),
        // Who created each task or note: 'user', or 'agent' for buoy:// links. Adds columns only.
        Migration(version: 4, name: "Source attribution", sql: """
            ALTER TABLE tasks ADD COLUMN source TEXT NOT NULL DEFAULT 'user';
            ALTER TABLE notes ADD COLUMN source TEXT NOT NULL DEFAULT 'user';
            """),
        // Agent-added tasks waiting for you to accept them. Adds a column only.
        Migration(version: 5, name: "Review gate for agent tasks", sql: """
            ALTER TABLE tasks ADD COLUMN pending_review INTEGER NOT NULL DEFAULT 0;
            """),
        // Projects (a kind of task, on one board) and recoverable agent deletes. Adds columns only.
        Migration(version: 6, name: "Projects board and agent deletes", sql: """
            ALTER TABLE tasks ADD COLUMN kind TEXT NOT NULL DEFAULT 'task';
            ALTER TABLE tasks ADD COLUMN board_column TEXT NOT NULL DEFAULT 'todo';
            ALTER TABLE tasks ADD COLUMN board_position REAL NOT NULL DEFAULT 0;
            ALTER TABLE tasks ADD COLUMN deleted_at REAL;
            ALTER TABLE notes ADD COLUMN deleted_at REAL;
            """),
        // Later: tasks parked out of Today. Adds a column only.
        Migration(version: 7, name: "Later", sql: """
            ALTER TABLE tasks ADD COLUMN later INTEGER NOT NULL DEFAULT 0;
            """),
        // The board hands work to an agent: Shaping · Ready · In progress · Done. Every
        // open project starts over in Shaping. Adds the agent's status and result.
        Migration(version: 8, name: "Agent board", sql: """
            ALTER TABLE tasks ADD COLUMN status TEXT NOT NULL DEFAULT '';
            ALTER TABLE tasks ADD COLUMN result TEXT NOT NULL DEFAULT '';
            UPDATE tasks SET board_column = 'shaping' WHERE board_column NOT IN ('shaping', 'ready', 'in_progress');
            """),
        // A project's delivery expectations: what done looks like. Adds a column only.
        Migration(version: 9, name: "Delivery expectations", sql: """
            ALTER TABLE tasks ADD COLUMN expectations TEXT NOT NULL DEFAULT '';
            """),
        // Level of effort in hours on any task or project, and your agent's order for
        // Today (NULL: not estimated / not ordered). Adds columns only; the board's Ready
        // for review column is just a new column value.
        Migration(version: 10, name: "Effort and agent order", sql: """
            ALTER TABLE tasks ADD COLUMN effort_hours REAL;
            ALTER TABLE tasks ADD COLUMN agent_rank REAL;
            """),
        // Your agent's suggestion for a task (Later, a Show On date or a due date), with its
        // reason and whether you dismissed it. Adds columns only.
        Migration(version: 11, name: "Agent suggestions", sql: """
            ALTER TABLE tasks ADD COLUMN suggested_move TEXT;
            ALTER TABLE tasks ADD COLUMN suggested_on TEXT;
            ALTER TABLE tasks ADD COLUMN suggestion_reason TEXT NOT NULL DEFAULT '';
            ALTER TABLE tasks ADD COLUMN suggested_at REAL;
            ALTER TABLE tasks ADD COLUMN suggestion_dismissed_at REAL;
            """),
        // A delegated card is a title and one Description (in `notes`), like a Kanban card.
        // Expectations move into the description as a closing "## Expectations" section, then
        // the old column is left empty (kept, never dropped). Nothing else changes, not even
        // updated_at. Brief.combined does the same join for links. The backup taken before
        // migrating holds the old layout.
        Migration(version: 12, name: "One description for delegated cards", sql: """
            UPDATE tasks SET notes = CASE
                    WHEN rtrim(notes, char(32, 9, 10, 13)) = ''
                        THEN '## Expectations' || char(10) || rtrim(expectations, char(32, 9, 10, 13))
                    ELSE rtrim(notes, char(32, 9, 10, 13)) || char(10) || char(10)
                        || '## Expectations' || char(10) || rtrim(expectations, char(32, 9, 10, 13))
                END
                WHERE trim(expectations, char(32, 9, 10, 13)) <> '';
            UPDATE tasks SET expectations = '' WHERE expectations <> '';
            """),
        // A Blocked column, like the Hermes Kanban board. Agents used to send a blocked card
        // back to Shaping (now Todo) with a status saying what they need: those cards move to
        // Blocked. Nothing else changes, not even updated_at.
        Migration(version: 13, name: "Blocked column", sql: """
            UPDATE tasks SET board_column = 'blocked'
                WHERE kind = 'project' AND board_column = 'shaping'
                  AND trim(status, char(32, 9, 10, 13)) <> '';
            """),
        // External control, all off until you turn it on: links to cards in another system,
        // named agent keys (stored only as a hash), an activity log, and a change feed
        // (an index on updated_at and the delegated_cards view). Changes no existing row.
        Migration(version: 14, name: "External control", sql: """
            ALTER TABLE tasks ADD COLUMN external_source TEXT NOT NULL DEFAULT '';
            ALTER TABLE tasks ADD COLUMN external_id TEXT NOT NULL DEFAULT '';
            ALTER TABLE tasks ADD COLUMN external_url TEXT NOT NULL DEFAULT '';
            CREATE UNIQUE INDEX tasks_external ON tasks(external_source, external_id) WHERE external_id <> '';
            CREATE INDEX tasks_updated_at ON tasks(updated_at);
            CREATE TABLE agent_keys (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                key_hash TEXT NOT NULL UNIQUE,
                can_control_board INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL
            );
            CREATE TABLE activity (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                at REAL NOT NULL,
                actor TEXT NOT NULL,
                source TEXT NOT NULL DEFAULT '',
                task_id TEXT,
                external_id TEXT NOT NULL DEFAULT '',
                action TEXT NOT NULL,
                outcome TEXT NOT NULL,
                detail TEXT NOT NULL DEFAULT ''
            );
            CREATE INDEX activity_at ON activity(at);
            CREATE VIEW delegated_cards AS
                SELECT t.id, t.title, t.notes AS description, t.kind,
                       CASE WHEN c.completed_at IS NOT NULL THEN 'done' ELSE t.board_column END AS board_column,
                       t.board_position, t.status, t.result, t.effort_hours,
                       t.external_source, t.external_id, t.external_url,
                       t.source AS added_by, t.created_at, t.updated_at, c.completed_at, t.deleted_at
                FROM tasks t LEFT JOIN completions c ON c.task_id = t.id
                WHERE t.kind = 'project' OR t.external_id <> '';
            """),
    ]

    public static var latestVersion: Int { all.map(\.version).max() ?? 0 }

    public enum MigrationError: Error, CustomStringConvertible {
        case newerThanApp(databaseVersion: Int, appVersion: Int)

        public var description: String {
            switch self {
            case let .newerThanApp(db, app):
                "This database was created by a newer version of Buoy (schema \(db); this app understands up to \(app)). Update Buoy to open it. Your data has not been changed."
            }
        }
    }

    /// Migrations that would run against `db`.
    public static func pending(for db: Database) throws -> [Migration] {
        let current = db.userVersion
        if current > latestVersion {
            throw MigrationError.newerThanApp(databaseVersion: current, appVersion: latestVersion)
        }
        return all.filter { $0.version > current }.sorted { $0.version < $1.version }
    }

    /// Brings `db` up to the latest schema.
    public static func migrate(_ db: Database) throws {
        for migration in try pending(for: db) {
            try db.transaction {
                try db.execute(migration.sql)
                try db.setUserVersion(migration.version)
            }
        }
    }
}
