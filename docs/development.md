# Development

## Commands

| Command | Result |
| --- | --- |
| `make build` | Optimized, locally signed app in `build/Recall.app` |
| `make run` | Build and open it |
| `make test` | Compile and run all checks |
| `./Scripts/test.sh ranking sync` | Run only the named sections |
| `swift Scripts/icon.swift` | Redraw `Resources/AppIcon.icns` |

To edit in Xcode, open `Package.swift`. Use `make run` to launch, because the app needs the `Info.plist` that `Scripts/build.sh` adds.

## Use a separate library

For a test run, quit any running copy and use a temporary folder for the index. Preferences such as the keyboard shortcut still belong to the app.

```sh
make build
RECALL_DATA="$(mktemp -d)" build/Recall.app/Contents/MacOS/Recall
```

Use generated files for tests. Never test with personal documents, and never commit an index.

## Tests

`Tests/Smoke.swift` is one program without a test framework, so it runs with the command-line tools alone. It covers everything except the views. Sections: `imports`, `formats`, `index`, `ranking`, `migration`, `sync`, `assistant`, `library` and `vision`.

- The first run can take a minute while macOS prepares text recognition.
- Some headless environments cannot run Vision. `RECALL_SKIP_VISION=1 make test` reports a skip if recognition fails there.
- The assistant section checks retrieval, citations, prompt size and stopping, with a stand-in for the model. It also prints a real answer, or why the model is unavailable, but does not judge the wording.

Check changes to the views in the running app, in light and dark mode, at the minimum window size and with Reduce Motion on.

## Change the database

1. Raise `Search.version` and add a step to `prepare` for the older version.
2. Only add to the schema. Derived data such as `ft` and `vectors` may be rebuilt, but `docs` holds notes and pins that exist nowhere else.
3. Extend the `migration` section with a database in the old format.

## Known limits

- Written answers have not been checked with Apple's model, which was not ready on the development Mac. Streaming, citations and stopping were checked with a stand-in, and the passage fallback in the app.
- Smart search is English only and approximate. Apple's sentence model gives unrelated short texts scores close to related ones.
- Recognized text has no positions, so matches are not marked on images.
- Ask treats each question separately.
- The app is signed locally and not notarized.

## Ideas for later

1. Mark matches on screenshots by storing text positions.
2. Follow-up questions in Ask that use the previous one.
3. A signed and notarized release with updates.
4. A stronger embedding model for Smart search, such as `NLContextualEmbedding`.
5. Spotlight or Shortcuts actions for search.
