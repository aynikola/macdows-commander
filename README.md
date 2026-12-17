# Macdows Commander

A native two-panel file manager for macOS, in the spirit of Windows Commander. Written in Swift and AppKit, keyboard first, with FTP, SSH, editors, document previews and a layered photo editor built in.

**English** · [Türkçe](README.tr.md)

**[⬇ Download for Mac (DMG, 13.9 MB)](https://github.com/aynikola/macdows-commander/releases/latest/download/Macdows-Commander-1.5.6.dmg)** · macOS 13+, Apple Silicon and Intel · [all releases](https://github.com/aynikola/macdows-commander/releases) · **[📖 Help with videos](https://aynikola.github.io/macdows-commander/help/)**

![Macdows Commander: file panels, terminal, code editor and image tool](docs/images/hero.jpg)

## Features

### Two panels, driven by the keyboard

- `Ins` or `Space` marks, `Shift`+click marks a range, `Ctrl+A` marks everything
- `F5` copies, `F6` moves, `F7` makes a folder, `Shift+F7` makes a text, HTML or Markdown file, `F8` deletes
- A file that already exists is never replaced without asking, and you can rename the copy instead
- A second, slower click on a name renames it in place
- Panels refresh by themselves when another program changes the folder
- Finder's colored tags show as dots after the name
- Drag the bar between the panels to resize them; the app reopens in the folders you left
- `F2` opens the same folder in the other panel, and the path box at the bottom takes a pasted path
- `⌘1`, `⌘2` and `⌘3` sort by name, size and date; `⌘4` puts the newest on top with folders and files mixed
- `F3` previews text, HTML, Markdown, images, PDF, video, sound, and Pages, Word, Excel and PowerPoint files
- `⌘P` prints what you are looking at
- Drag files in from Finder, or out to it
- Search by name and content, browse zip and tar archives, keep favorite folders
- `F11` opens the Mac's share menu, and `⌥F2` compares two files
- `Ctrl+Q` shows size and info in the other panel and follows the cursor; `⌥F3` previews the file under the cursor there as you arrow through the list
- `F12` opens an AI chat in the other panel; `Shift+F12` shows the folder in Finder

![Marking files, size and info, and a preview that follows the cursor](docs/gifs/en-panels.gif)

### Windows Commander commands

- **Multi-rename** (`Ctrl+M`): masks such as `photo_[C]_[Y]-[M]-[D]`, find and replace (regular expressions too) and letter case, with the new names shown as you type
- **Synchronize folders** (`Ctrl+Shift+S`): compares the folders of the two panels, here or on a server, and copies what is missing or newer; nothing is deleted
- **Mark by mask** with `Num +`, unmark with `Num -`, invert with `Num *`; copy the marked names or full paths with `Ctrl+C` and `Ctrl+Shift+C`
- **Folder tabs** in each panel: `Ctrl+T`, `Ctrl+W`, `Ctrl+Tab`
- **Change attributes**: permissions (also on FTP and SSH) and file dates
- **Split** a big file into numbered parts with a `.crc` file, and **join** them again with the CRC checked

| Multi-rename | Synchronize folders |
|---|---|
| ![Multi-rename with the new names shown as you type](docs/gifs/en-multi-rename.gif) | ![Two folders compared, with arrows for what will be copied](docs/gifs/en-sync.gif) |

More clips in the **[help](https://aynikola.github.io/macdows-commander/help/)**.

### Servers

FTP, FTPS and SFTP with saved connections in the Site Manager (`⌘K`), kept in the Keychain. SSH terminals are a separate list: `⌥F10` opens the one you pick in a terminal window of its own, connected at once, and several windows line up against the Macdows window and can then be moved and resized freely. An SSH connection takes a password, a `.pem` key, another connection as a hop, or a direct command such as `ssh -p 2222 root@host`; it is added from the same list or from *File → SSH Connections* (`⌘⇧K`).

![Saved servers, one connecting through a gateway](docs/images/servers.jpg)

### Code editor (F4)

Colors for HTML, CSS, JavaScript and PHP, with syntax errors shown on their line. Find and replace, go to line, duplicate and delete lines, Save As. Encodings and line endings are kept as they were.

![Code editor showing a PHP syntax error on its line](docs/images/code-editor.jpg)

### Word and Excel files (F4)

`F4` on a Word file (.docx, .doc, .rtf, .odt) opens its text, bold, lists and tables in the writing editor as a new document, to save as .docx or HTML. `F4` on an .xlsx file opens a small sheet editor: values and formulas (`=SUM(A1:A5)`, `+ - * /`, AVERAGE, MIN, MAX, COUNT) of the first sheet, rows and columns to add or remove, saved as .xlsx or CSV. Colors, charts and other sheets are not kept, so the first save asks.

### Writing editor (F10, ⌥F4)

Write directly on the page in HTML or Markdown, with the source one key away. A live preview beside the page shows the document as it will be saved, and the picture button opens a small file manager to choose an image from the document's folder, from Finder, or by web address. The toolbar shows the format at the cursor, tables gain and lose rows and columns, and pasted text keeps only what the toolbar can make: other tags, attributes and scripts are removed.

**Save As** converts the document: HTML, Markdown, PDF, Word (.docx) or Pages. PDF, Word and Pages are copies; the document you are writing stays as it is. Saving to Pages needs the Pages app, and macOS asks once for permission to control it. `⌘P` prints.

| | |
|---|---|
| ![Writing editor](docs/images/writer.jpg) | ![Colored boxes in the writing editor](docs/images/writer-boxes.jpg) |

### Viewer and image tool (F3)

Pictures open at their real size, including PSD and HEIC; `Enter` shows all of them as thumbnails (size adjustable) and back, and a button fits the picture to the window or shows it at 100%. Crop, change the image or canvas size, rotate, flip, and add text with a color and a shadow. Save As converts to PNG, JPG, WebP or GIF. PDF pages open too, and can be saved as images. HTML and Markdown files show as pages or as source; scripts in them don't run.

| | |
|---|---|
| ![Adding text with a shadow](docs/images/image-text.jpg) | ![Cropping a picture](docs/images/image-crop.jpg) |

![Markdown shown as a page](docs/images/markdown-preview.jpg)

### Macdows Photo Magic

The **✨ Macdows Photo Magic** button on a picture preview opens a layered editor:

- Layers you can hide, reorder, fade, move and resize; put a transparent PNG on top of a photo
- Cut out the subject from its background (macOS 14 or newer)
- Crop freely or to a ratio (1:1, 4:3, 3:2, 16:9, 9:16…), and resize
- Text with any font and color, an outline and a shadow
- Eraser, brush, magic eraser, rectangle, ellipse and lasso selections, color picker
- Export as PNG, JPG, WebP or GIF, or print

### Documents and video

`F3` opens Pages, Word, Excel, PowerPoint, Numbers, Keynote and OpenDocument files through the Mac's Quick Look. Word documents print from the viewer; spreadsheets, slides and Pages documents print from their own app.

Under a video, make a looping **GIF** from the second you choose, take a **screenshot** of the moment, or write **a picture every second** into a folder.

### AI help (F12, and in Write)

Chat with an AI in the other panel, or let it help while you write: fix spelling, improve, shorten, translate, continue. Free choices: Google Gemini, Groq, Cerebras, Mistral, GitHub Models and OpenRouter's free models, each with a free key. Grok (xAI), Claude and any OpenAI-compatible server work too. Nothing is sent until you ask, and keys stay in the Keychain.

![An AI answer formatted as a table, about the file at the cursor](docs/gifs/en-ai-chat.gif)

### Compare files

Two files side by side and lined up, with changed, added and removed lines in color. Each side shows its size and date, and says which file is newer.

![Two versions of a file compared](docs/images/compare.jpg)

### Terminal

A terminal under the panels, with a row of Git buttons. Commands that only look run at once. Those that change something wait for you to press Enter.

![Terminal with Git buttons](docs/images/terminal-git.jpg)

### Themes

Default dark, Light, Cream and Classic, from the View menu, with a choice of fonts and sizes.

| | |
|---|---|
| ![Default dark theme](docs/images/theme-default-dark.jpg) | ![Light theme](docs/images/theme-light.jpg) |
| ![Cream theme](docs/images/theme-cream.jpg) | ![Classic theme](docs/images/theme-windows-commander.jpg) |

Press `⌥F1` in the app for every shortcut and the manual, in English or Turkish.

## Download

[Download the DMG](https://github.com/aynikola/macdows-commander/releases/latest/download/Macdows-Commander-1.5.6.dmg), open it and drag **Macdows Commander** onto the **Applications** folder next to it. It runs on Apple Silicon and Intel Macs with macOS 13 or newer. A zip of the app is also on the [Releases](https://github.com/aynikola/macdows-commander/releases/latest) page.

The app isn't signed by an Apple developer account yet, so macOS asks once before opening it:

- **macOS 14 and earlier:** right-click the app, choose **Open**, then **Open** again.
- **macOS 15:** try to open it, close the warning, then click **Open Anyway** at the bottom of **System Settings → Privacy & Security**.

## Build

Needs macOS 13 or newer and the Swift toolchain.

```bash
scripts/build-app.sh
open "build/Macdows Commander.app"
```

`scripts/package.sh` builds the app and puts a DMG and a zip in `build/` for sharing. The DMG window with the arrow to Applications needs `pip install dmgbuild`; without it the DMG is plain.

If F keys change the brightness or volume on your Mac, press them with `Fn`, or turn on standard function keys in System Settings.

## Test

```bash
swift test
```

The tests against live servers are skipped unless `MC_TEST_DIR` is set. See `scripts/test-servers.sh`.

## Built with

[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for the terminal and [libwebp](https://github.com/SDWebImage/libwebp-Xcode) for saving WebP. Their licenses are in the app under Help → Open Source Licenses.

The screenshots use a sample folder and made-up servers. The photo is [Pink mountain sunset](https://commons.wikimedia.org/wiki/File:Altm%C3%BCnster_-_Pink_mountain_sunset.jpg) by simon, under CC0.

## License

[MIT](LICENSE)
