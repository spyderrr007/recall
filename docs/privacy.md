# Privacy

Recall indexes only what you add. It has no account, analytics or server, and it makes no network requests of its own. Text recognition, Smart search and Ask use Apple frameworks that run on your Mac. Opening a saved link hands it to your default browser.

## What is stored

One SQLite database at `~/Library/Application Support/RecallLocal/index.sqlite` holds:

- extracted text, file names, paths, sizes and dates
- your links, titles, notes and pins
- vectors for Smart search
- the folders you added, files that failed, and files you removed from a tracked folder

Your settings are in the app's preferences. macOS makes the thumbnails and may cache them, as it does for Finder. Questions, answers and import reports are kept in memory until you quit.

Recall restricts the library folder and database to your macOS account. Other software running under that account may still be able to read them. Recall stores the database without its own encryption. If you enable FileVault, it protects the disk while your Mac is off. Time Machine and other backups may contain copies of the library.

## What is refused

Recall skips files that are likely to hold secrets:

- names such as `credentials`, `passwords2024`, `api_keys`, `accessKeys`, `private-key`, `id_rsa`, `recovery codes`, `service-account` and `kubeconfig`. Source files named after a feature, such as `PasswordResetView.swift`, are allowed.
- folders named `secrets` or `credentials`, hidden files, and system and app data folders
- any file whose text contains a PEM or PGP private key, including keys inside JSON, or an AWS access key ID

If a file that is already indexed turns out to be one of these, for example after an update of Recall, the next sync or check removes its text and reports it.

These checks can miss secrets. Keep sensitive folders out of Recall.

## Erase

- **Remove from Recall** deletes one document and overwrites its data in the database. The text stays in memory until the Undo message disappears.
- **Settings › Privacy › Clear Local Index…** deletes all documents, links, notes, pins and tracked folders. It stops a running import or sync first.

Neither affects your original files or existing backups. To remove everything, quit Recall and delete the `RecallLocal` folder.

## Ask

The question and up to six passages go to Apple's on-device model. Text in your documents is given to the model as quoted material. Only citations of your own documents can be clicked in an answer, so a document cannot place a link there.
