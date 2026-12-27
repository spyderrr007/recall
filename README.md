# Recall

Search notes, code, documents, PDFs and screenshots by what they say. Recall indexes the files you choose on your Mac and works without an account or API key.

![Searching a library in Recall](docs/images/search.jpg)

![Colored code with matches marked](docs/images/code.jpg)

- **Search by content.** Keyword results first, then related passages found by meaning.
- **Read screenshots and scans.** Text in images and scanned PDF pages is recognized on device.
- **Preview the original.** View images and PDFs, browse syntax-highlighted code, or switch to extracted text to see matches.
- **Stay current.** Folders you choose can sync as files change.
- **Quick Search.** Press ⌥⌘K from any app while Recall is running.
- **Ask questions.** Ask shows matching passages. Written answers with citations require macOS 26 or later and a ready Apple Intelligence model.

## Start

You need macOS 14 or later and a current Xcode or its command-line tools.

```sh
git clone https://github.com/spyderrr007/recall.git
cd recall
make run
```

Click **Try Six Examples**, or drop a folder on the window. The first launch prepares macOS text recognition in the background, which can take a minute. You can use the app meanwhile.

If you already have a checkout, run `make run` from the project folder. It creates a locally signed app in `build/Recall.app` for the Mac that built it. This build has no Apple notarization.

## Upgrade from 0.1

Quit Recall with **⌘Q** before opening the new build. Recall upgrades your existing library on launch. If you keep links or notes only in Recall, back up `~/Library/Application Support/RecallLocal/` while the app is closed.

## Documentation

| Guide | What it covers |
| --- | --- |
| [User guide](docs/user-guide.md) | Adding files, searching, folders, quick search, asking questions, shortcuts, troubleshooting |
| [Privacy](docs/privacy.md) | What is stored, where, what is refused, and how to erase it |
| [Architecture](docs/architecture.md) | How the parts fit together, the database, and why key decisions were made |
| [Development](docs/development.md) | Building, testing, measuring, and what to work on next |
| [Changelog](CHANGELOG.md) | What changed in each version |
