# Recall

Personal search for macOS 14+. Index only the documents you select. The first launch has an empty library. Click **Try six examples** and search for `docker`, `orders` or `seaside vacation and pictures`. The last query uses the optional English sentence model on your Mac.

## Run locally

Use a Mac with a current Xcode or command-line toolchain. No API keys, external packages or background service are needed.

```sh
make run
make test
```

`make build` creates a locally signed application in `build/Recall.app`. It is for local development and has no Apple notarization. To edit in Xcode, open `Package.swift`. The standalone smoke tests run from `make test`. They generate temporary fixtures for the database, PDF and image checks. If a headless build cannot create a Vision pixel buffer, `RECALL_SKIP_VISION=1 make test` allows a reported skip of the OCR checks on failure.

## Daily use

- **⌘O** adds local files or a small folder. **⌘L** stores a bookmark with your title and notes. The app does not fetch the page.
- After importing or refreshing, click **Import details** in the footer to see which files were indexed, skipped or failed. Fix failed files in place and choose **Retry failed**. For a skipped format, export a supported copy and add it separately. The report stays in memory. A failed refresh keeps the last indexed text and pin.
- **⌘K** focuses search. Type part of a filename or a few keywords, use ↑ and ↓ to preview, and press Return to reveal the file in Finder or open a bookmark. Escape clears the query.
- Use the pin button for favorites and the copy button for the indexed text. Filter by type or turn off Smart search for keyword-only results.
- The ••• menu refreshes known files. Re-add a folder to pick up new files. Remove obsolete entries manually. Removing an entry never deletes the source file.

## Local data

Recall keeps extracted text, filenames, paths, URLs, pins and vectors in a local SQLite database at `~/Library/Application Support/RecallLocal/index.sqlite`. The database is not encrypted by the app. It may be included in computer backups. No tracker or remote model is used. Opening a link uses your default browser. Avoid secrets and confidential folders. A filename filter skips some common credential files but cannot detect secrets in content. Clear local index erases the active database contents, including manually saved links. It does not erase backups.

The importer limits a selection to 500 supported files, 20 MiB each. It skips hidden paths, package descendants, common dependency folders and symlinks encountered during folder scans. It handles UTF-8 documents and code, the first 120 pages of selectable-text PDFs and supported screenshot formats through Vision. Extracted text is capped at 120,000 characters and plain text at 240,000 input bytes. Image-only PDFs need a separate OCR step.

## Design

- SwiftUI and AppKit for the window, keyboard controls and system file picker.
- `Reader.swift` extracts local content. `Search.swift` serializes writes in an actor and updates FTS5, metadata and vectors transactionally. File paths are normalized for duplicate imports.
- Full-text prefix results rank first. Related English passages come from Apple's local Natural Language embeddings and cosine similarity over the opening sentence and first 12 overlapping passages. Related hits are approximate. With no installed model the keyword index still works.
- `Import.swift` handles file imports, refreshes and retries. `Recall.swift` coordinates progress, cancellation and selection. `Views.swift` contains the library, import report, preview pane and bookmark sheet.
