# Changelog

## 1.2.0

**Optional external control for the Delegated board**, so another system (a task board, an
agent platform, a script) can be the source of truth for some cards. Nothing changes unless you
turn it on: every existing link works as before, with the same messages.

- **Who controls this board** (Settings ▸ Delegated): **User only** (the default, as before),
  **Shared** (trusted keys can move cards to any column, including Done) or **External** (the
  other system owns its cards: you can still edit them, but Buoy warns that it will overwrite
  your change). Buoy asks before switching to Shared or External; switching back changes no
  cards.
- **Named keys** (Settings ▸ Agent ▸ Other keys): give each integration its own key. Buoy shows
  it once and keeps only a fingerprint. Only a named key with **Can control Delegated columns**
  gets the extra powers; your existing key keeps today's rules.
- **Linked cards.** Projects take `external_source`, `external_id` and `external_url` on `add`
  and `update`, and `update` and `delete` can find a card by `external_id`. Linked cards show
  **Managed by …**, which opens the other system's item. Re-adding a card the system deleted
  in the last 30 days restores it.
- **Activity** (Settings ▸ Agent ▸ Activity, and the `activity` table): every link from a known
  key, with the key's name, the card and the outcome. Kept 90 days.
- **Change feed**: the read-only `delegated_cards` view lists every Delegated card with its
  `updated_at`, so a sync can ask what changed since its last read. See URL_SCHEME.md.
- **Your database is updated automatically.** On first launch Buoy backs it up
  (`Backups/Buoy-before-migration-v13-to-v14-….sqlite`), then adds the new columns, tables and
  view. No existing task or card changes.

## 1.1.0

**Delegated cards are now a title and one Description**, like a card on a Kanban board.

- **One Description field.** On the Delegated board, the separate Why / context and Delivery
  expectations boxes are replaced by a single, taller markdown **Description**. Your own to-dos
  are unchanged: they keep Notes.
- **A template for new cards.** A card you create in Buoy (New Project, or ⌘N on the board)
  starts with five sections to fill in: Goal, What I want, Context, Done when and Constraints.
  When you save, prompts you didn't write over are dropped, so your agent never reads them as
  part of the brief. Delegating a to-do keeps its notes as the Description; a to-do with no notes
  gets the template. Cards your agent adds through buoy:// links never get it.
- **Your existing cards are moved over automatically.** On first launch Buoy backs up your
  database (`Backups/Buoy-before-migration-v11-to-v13-….sqlite`), then, for every card with
  expectations, appends them to its notes as a closing `## Expectations` section (notes first,
  then a blank line). Nothing is removed: cards with no expectations are untouched, and so is
  everything else about every task and card.
- **buoy:// links take `description`** on `add` (with `kind=project`) and `update` for
  projects. `notes` and `expectations` still work and are folded into the description, so
  existing agent links keep working. See URL_SCHEME.md.

**The board's columns match the Hermes Kanban board: Todo · Ready · Running · Blocked · Review ·
Done.**

- Shaping is now **Todo**, In progress is **Running**, and Ready for review is **Review**. Only
  the names changed: the values stored in the database and used in links are the same
  (`shaping`, `in_progress`, `review`), and links also accept `column=todo` and `column=running`.
- **A new Blocked column.** When your agent needs something from you, it moves the card to
  Blocked with a status saying what (`column=blocked`, status required). Only you move it out,
  which clears that status. Agents that still send a blocked card back to Todo (`column=shaping`)
  land it in Blocked instead.
- Cards your agent had already sent back to Shaping with a question move to Blocked when you
  upgrade (after the same backup). Nothing else moves.

**For agents reading the database:** a delegated card's Description is stored in
**`tasks.notes`** (the same column as a to-do's notes). **`tasks.expectations` is no longer used
and is always empty.** A card's column is in **`tasks.board_column`**: `shaping` (Todo), `ready`,
`in_progress` (Running), `blocked` or `review`. The database schema is now version 13.

## 1.0.4

- Rename a task without opening it: click a selected task's title again, press Return, or
  right-click ▸ Rename.
- Clicking into the title of an open task works with a single click.

## 1.0.3

- "Convert to Project" is now **Delegate**.

## 1.0.2

- Opening a card under Delegated no longer crashes Buoy.

## 1.0.1

- The Delegated brief boxes span the full card, what you type always shows up, and quotes and
  dashes stay exactly as typed.

## 1.0.0

- First public release.
