# Continue Recall

Recall is a local personal search app for a software engineer on macOS. This repository is the working project. Version 0.2.0 is implemented. Start with [README.md](README.md), then [docs/architecture.md](docs/architecture.md) and [docs/development.md](docs/development.md), which lists the commands, known limits and next ideas.

Rules for this project:

- Keep user documents opt-in. Use generated fixtures for verification, and set `RECALL_DATA` so development never touches the real library.
- Do not upload the search database. Leave private folders, unrelated work, cloud services and remote repositories alone unless requested.
- Commit only when requested.
- Keep keyword search usable when a model is unavailable, and leave folder syncing off until the user enables it.
