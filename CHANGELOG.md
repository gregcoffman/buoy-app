# Changelog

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
