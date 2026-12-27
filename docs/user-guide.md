# User guide

## Add documents

Drop files or folders anywhere on the window, click **Add**, or press ⌘O.

| Type | Formats |
| --- | --- |
| Notes | txt, md, csv, tsv, log, org, rst, tex, rtf, doc, docx, odt, and files named README, LICENSE or CHANGELOG |
| Code | Common source, markup and configuration files such as swift, py, js, ts, go, rs, java, sql, sh, html, css, json and yaml, and files named Makefile or Dockerfile |
| PDFs | Selectable text, and scanned pages through text recognition |
| Images | png, jpg, heic, tiff, webp, gif, bmp and avif, through text recognition |

Text files are read first, so your notes are searchable while images are still being read. You can keep searching during an import. **Stop** ends it after the current files, and **Details** then offers to continue. If a folder sync is running when you add files, your files go first.

Limits:

- A selection, or a synced folder, can hold up to 2,000 supported files of up to 20 MiB each.
- Recall indexes the first 120,000 characters of a file and the first 120 pages of a PDF. Up to 25 scanned pages per PDF are recognized. A partly indexed file says so in its preview.
- Images without readable text are reported as failed.

Recall skips hidden files, symlinks, app packages, files stored only in iCloud, and folders such as `node_modules` and `build`. To include one of those build folders, add it directly. Files that look like credentials are refused. See [Privacy](privacy.md).

### Import details

Click **Details** in the footer to see what was indexed, partly indexed, skipped or failed, with the reason for each. Fix a file and choose **Retry Failed**. The report is kept until your next import or until you quit. Later folder syncs add to it.

## Search

Start typing. Results update as you type, and the best match is selected.

- All words must appear, in any order. The last part of a word can be missing: `dock comp` finds *docker compose*.
- Terms with symbols match as typed: `user_id`, `192.168.1.10`, `C++`.
- If few documents contain every word, Recall adds documents that contain some of them, and words inside other words, such as `profile` in `getUserProfile`.
- **Smart** also finds English passages with a similar meaning. They appear under **Related** with a ✦. They are approximate and work best with a phrase of two or more words.

Use the sidebar to search one type, pinned items or a single folder.

### Preview

![A PDF opened at the search terms](images/pdf.jpg)

Images and PDFs show the original file. Switch to **Text** to read what Recall found in it. Pinch or double-click an image to zoom. PDFs open at the first place your words appear together. In text and code, ⌘G steps through the matches.

If a file was moved or deleted, its indexed text is still available.

### Remove

**Remove from Recall** deletes the indexed copy, never your file. Choose **Undo** in the message that follows, or press ⌘Z before the message disappears. After you type something, ⌘Z undoes the typing instead, and the **Undo** button still restores the document.

## Save links

Press ⌘L to save an address with a title and notes. Recall searches them but does not fetch the page. If you save an address again, Recall adds the earlier notes to what you typed and lets you check the result before saving. Use **Edit Link…** in the item's menu to change one later.

## Folders

A folder you add appears in the sidebar. Right-click it, or open **Settings › Folders**, to turn on **Keep in Sync**. It is off by default.

- A synced folder is checked when Recall opens, when its disk is connected, and a few seconds after its files change.
- New and changed files are indexed. Unchanged files are not read again.
- When a file disappears, its text stays. **Details** lists missing files and can remove them together.
- A file you remove from Recall does not return with a sync. Add it again to bring it back.
- **Stop Tracking** ends syncing and keeps the indexed documents.

⌘R syncs all tracked folders once, including those that are not kept in sync.

## Quick search

![Quick search over another app](images/quick.jpg)

Press ⌥⌘K in any app. Type, move with ↑ and ↓, then press Return to show the document in Recall or ⌘Return to open the original. If the original is gone, Recall shows its indexed text.

The shortcut works while Recall is running, even with its window closed. Choose another combination or turn it off in **Settings › General**. To have it available after a restart, add Recall to **System Settings › General › Login Items**.

## Ask

Choose **Ask** in the sidebar or press ⌘J, then type a question. Recall finds the passages that fit best and Apple's on-device model writes a short answer from them. Click a citation or a source to open the document.

![Matching passages for a question](images/ask.jpg)

Written answers need macOS 26 or later with Apple Intelligence turned on. Without it, Recall lists the matching passages instead.

Each question is answered on its own, so include the subject every time. Check important answers against their sources, because the model can be wrong. Questions and answers disappear when you quit.

## Keyboard

| Keys | Action |
| --- | --- |
| ⌥⌘K | Quick search from any app |
| ⌘K or ⌘F | Go to the search field |
| ↑ ↓ | Move through results |
| Return | Show the file in Finder, or open the link |
| ⌘Return | Open the original |
| ⌘Y | Quick Look |
| ⌘G, ⇧⌘G | Next or previous match |
| ⌘D | Pin or unpin |
| ⇧⌘C | Copy the indexed text |
| ⇧⌘R | Show in Finder |
| Esc | Clear the search |
| ⌘O | Add files or a folder |
| ⌘L | Save a link |
| ⌘R | Sync folders now |
| ⌘J | Ask. Return or ⌘Return sends the question |
| ⌘1 to ⌘7 | All items, pinned, and each type |

Animations follow **Reduce Motion** in System Settings › Accessibility.

## Troubleshooting

**The first screenshots take a long time.** macOS prepares its text recognizer on first use and may repeat this after a macOS update or when the app moves. Look for *Preparing text recognition* in the footer. This took 40 to 60 seconds on the development Mac. Later imports depend on the size and number of images. You can search existing items while you wait.

**A document is missing from the results.** Open **Details** after adding its folder to see whether it was skipped or failed. Check that the sidebar is on **All Items**.

**The shortcut does nothing.** Another app may use it. Settings shows a warning when macOS reports a conflict, but macOS does not notice every one. Choose a different combination.

**Ask only lists passages.** The message above the list says why. After turning on Apple Intelligence, macOS downloads the model before it can be used.

**Recall can't open its index.** The message shows the reason. Choose **Try Again** after freeing disk space or closing another copy of Recall. If the file is damaged, quit Recall, move `index.sqlite` out of the folder named in [Privacy](privacy.md), and add your files again. Links and notes exist only in that file, so keep it.
