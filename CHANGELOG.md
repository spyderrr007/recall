# Changelog

## 0.2.0

### Added

- Previews of the actual image or PDF, and colored code and Markdown, with matches marked and stepped through with ⌘G.
- Folder sync that finds new, changed and missing files. It is off until you turn it on for a folder.
- Quick search from any app with ⌥⌘K, a menu bar item, and a Settings window.
- Ask, which answers questions from your documents with Apple's on-device model and cites its sources.
- Undo after removing a document, editing of saved links, drag and drop, and a menu command for every item action.
- Support for rtf, doc, docx, odt, scanned PDF pages, more image and code formats, UTF-16 and older text encodings, and screenshots in languages other than English.
- A sidebar with counts, thumbnails, animations that respect Reduce Motion, and an app icon.

### Improved

- Screenshots become searchable about twice as fast. Refreshing files that have not changed no longer reads them.
- macOS text recognition is prepared at launch instead of during the first import.
- Text in 4K, 5K and tall screenshots is read in full. Most of it was missed before.
- Searching 2,000 documents is two to four times faster, and search stays responsive during an import.
- A natural sentence, part of an identifier, or a term such as `C++` or `192.168.1.10` finds the right document.

### Fixed

- Saving a link again no longer replaces its notes.
- Return no longer opens a result from the previous query, and a new search selects the best match.
- An import no longer changes what you are reading or clears your search.
- Closing the window no longer quits the app and stops an import.
- A locked or damaged index shows an error instead of an empty library.
- Shortened documents, skipped build folders and unfinished imports are reported.
- Removed text is also erased from the search index file.
- Files that contain private keys, or have common credential names, are refused, and ordinary source files such as `PasswordResetView.swift` are not. Text from such files that is already indexed is removed at the next sync or check.

Existing libraries are upgraded when first opened. Text, links and pins are kept.

## 0.1.0

- Local search over notes, code, PDFs, screenshots and saved links, with pins and import reports.
