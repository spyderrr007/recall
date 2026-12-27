# Architecture

Recall is one SwiftUI app target with no third-party dependencies. It uses SQLite with FTS5, Natural Language, Vision, PDFKit, FSEvents and, where available, Foundation Models.

```
 files ──► Reader ──► Search (actor, SQLite) ◄── queries ── Library (main actor) ◄── views
            ▲              │        ▲                          │        │
            │              ▼        │                          │        ├── QuickPanel ◄── HotKey
        importFiles     Encoder (actor)                        │        └── Conversation ──► Assistant
            ▲          sentence vectors                        │
            └──────────── Watcher (FSEvents) ──────────────────┘
```

| File | Responsibility |
| --- | --- |
| `Reader.swift` | Decides which files may be read and extracts their text. No state. |
| `Search.swift` | Owns the database: schema, writes, ranking, vectors, tracked folders. `Encoder` wraps the sentence model. |
| `Import.swift` | Runs an import, refresh, sync or retry and reports the outcome of every file. |
| `Library.swift` | App state: query, selection, import progress, undo, folders, shortcut. |
| `Watcher.swift` | Turns file system events into "this folder changed". |
| `Assistant.swift` | Builds the prompt, streams the answer, validates citations, and keeps the conversation. |
| `Shortcut.swift`, `QuickPanel.swift` | The global hot key and the panel it opens. |
| `Highlighter.swift` | Colors code and Markdown without changing the text. |
| `Recall.swift` | Entry point, app delegate, menus, and the actions shared by menus and context menus. |
| `Views.swift`, `Preview.swift`, `AskView.swift`, `Sheets.swift`, `SettingsView.swift`, `Theme.swift` | The interface. |

## Importing

1. `Reader.files` lists supported files and records why others were skipped.
2. Files whose size and modification date match the index are dropped. This makes a repeated import or sync cheap.
3. Text files are queued before images. Up to three files are read at a time.
4. Each result is written in its own transaction, so stopping or quitting keeps what is done.
5. `embedNext` later adds vectors, one document at a time. The `embedded` column records progress, so this resumes after a restart.

A sync is an import of a tracked folder that also lists files gone from disk. It keeps their text until the user removes it. Folders are checked one by one, so a problem with one does not stop the others.

`Search.update` stores what a sync or refresh has read. Inside its transaction it checks again that the user has not removed the file, stopped tracking the folder or cleared the index in the meantime.

### Why it works this way

These were measured on an 8-core Apple silicon Mac with macOS 27.2.

- **Vision deadlocks when it fills Swift's thread pool.** Eight parallel requests on eight cores never returned. More than two or three gave no speedup. `readers` therefore caps the number.
- **`NLEmbedding` crashes when two threads use it.** All calls go through the single `Encoder.english` actor.
- **Vectors cost more than text recognition**, about 50 ms per 700-character passage. Computing them after the text is stored makes documents searchable sooner and keeps search responsive during an import.
- **The first recognition in a newly installed app takes 40 to 60 seconds** while macOS compiles the model. `prepareRecognition` does this at launch. The result is cached for the app's location and macOS version.
- **Vision shrinks large images, so small text disappears.** One pass over a 5120×2880 screenshot with 315 labels read 1 of them. Images longer than 3,100 pixels are read in overlapping tiles of up to 2000×1400. Each word is taken from the tile that holds its middle, so words on an edge are read once and whole: 599 of 600 in the test image.

## Database

`docs` holds one row per document, keyed by path, `link:<url>` or `example:<n>`. `ft` is the FTS5 index over title and body. `vectors` holds passages and their unit-length vectors. `folders` lists tracked folders. `failures` remembers files that could not be read, so a sync does not retry them until they change. A row without a size marks a file the user removed from a tracked folder.

`PRAGMA user_version` is the schema version. Migrations run in one transaction and only add columns, tables and indexes, so version 0.1 can still open an upgraded database. An index from a newer version is refused, not modified.

`secure_delete` is on for the database and for FTS5, so removed text is overwritten. The journal stays in rollback mode, because a write-ahead log would keep removed text for longer and one connection gains nothing from it.

SQLite errors are thrown. An index that cannot be read must never look like an empty library.

## Ranking

1. Documents that contain every term, ordered by `bm25` with titles weighted six to one. If a term has symbols, documents that contain it exactly as typed come first.
2. When fewer than five are found: documents that contain the terms inside other words.
3. Then **Related**: documents with some of the terms, and passages with a similar meaning, merged by reciprocal rank.

The sentence model scores unrelated short texts almost as high as related ones. Meaning therefore only fills in when there are few keyword matches, and must score higher when there are any. It is not used for single words or for source code.

Ask uses the same merge to pick up to six passages.

## State

`Library` holds everything the views show. It uses the Observation framework, so a view updates only for the properties it reads. Properties that no view shows are marked `@ObservationIgnored`. Four rules prevent stale screens:

- Results remember the request that produced them. A changed query or scope selects the best match. Any other refresh keeps the selection.
- `Document` carries an entry, its note and its file together, so a preview never pairs one title with another file.
- Return waits for the current query, so a fast typist never opens an older result.
- A long list holds its newest 500 items, plus the selected one wherever it is.

## Assistant

`Assistant.issue` is nil when the model can be used. Otherwise the passages are shown with the reason. The prompt labels the sources `[S1]`, `[S2]` and limits each to about 1,000 bytes to fit the model's small context. Look-alike labels inside documents are rewritten first. In the answer, only labels that match a source become links, and any other link is removed. A paper's own `[2]` stays plain text.

## Interface

`Motion` defines three animations and turns all of them off with Reduce Motion. Use these instead of new timings. Results of a new search appear at once. Only items that arrive or leave under the same search are animated.

Three things made typing and browsing stutter and are worth avoiding: `MenuBarExtra`, which redraws its icon on every window update, `ViewThatFits` in an animated pane, which measures every option on each frame, and images that are not in the screen's format, which Core Animation converts on the main thread. `ItemActions` defines what can be done with a document once, for the menu bar, context menus and the preview.
