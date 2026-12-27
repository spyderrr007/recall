# Continue Recall in Codex

Build a useful local personal search app for a software engineer on macOS. This repository is the working project. The app uses native SwiftUI, SQLite FTS5, Natural Language, PDFKit and Vision. See README.md for the commands and data boundaries. A first version is already implemented.

Keep user documents opt-in. Use generated fixtures for verification. Leave private folders, unrelated work, cloud services and remote repositories alone unless requested.

## Current state

Continue in this checkout. The local build and all 22 smoke checks passed on the development Mac, including generated screenshot OCR and blank-image handling. Vision may fail to create a pixel buffer inside a restricted runner. See README.md for the explicit skip option.

The footer opens a per-file import report. Retry rechecks failed files at their original paths. The report stays in memory. Tests cover mixed imports, repaired files, symlink substitution and pin retention on refresh.

## Next iteration

1. Add opt-in folder refresh that previews new, changed and missing paths, then a keyboard-accessible quick-search panel. Leave background monitoring off until enabled.
2. Later, prototype linked related documents and grounded local Q&A with citations. Keep keyword search usable when a model is unavailable.

Use incremental commits only when requested. Do not upload the local search database or test with personal documents.
