# Rewarp

**Rename a file's ending in Finder, and the file really becomes that format.**

`holiday.heic` → `holiday.jpg`. `letter.docx` → `letter.en.docx`: the same letter in English, layout kept,
translated on your Mac. A folder named `Scans` → `Scans.pdf`: one PDF of its pictures and PDFs.

Rewarp is a free menu bar app for the Mac. It watches the folders you pick, and when you change a
file's name it converts the file right there, on your Mac. The original is kept, so renaming it back
gives you exactly the file you started with.

![holiday.heic renamed to holiday.jpg in Finder; Rewarp's note under the menu bar says 267 KB, now 501 KB, with an Undo button](docs/images/rename.png)

## What it does

- **Translation:** put a language between name and ending and the file comes out translated:
  `letter.en.docx`, `deck.fr.pptx`, `budget.de.xlsx`, `notes.it.txt`. Word, PowerPoint and Excel files
  keep their layout. It mixes with converting: `letter.en.pdf` is the English PDF, `talk.fr.srt` French
  subtitles for an English recording, `menu.en.txt` the English text of a photographed menu. Translated on your Mac
  by Apple's Translation, in the languages it knows; a language macOS hasn't loaded yet is downloaded
  once, after you click Download. Translation needs macOS 26.
- **Folders:** rename a folder to `Scans.pdf` and its pictures and PDFs become one PDF, in Finder's order.
  The folder itself is named back and stays as it was.
- **Pictures:** HEIC, JPG, PNG, WebP, BMP and more become JPG, PNG, WebP, HEIC, AVIF, TIFF, GIF, BMP,
  JPEG 2000, ICO, ICNS or PDF.
- **Video:** MOV and MP4 become each other (repackaged without quality loss when the codec fits), a GIF
  of up to 60 seconds, or just the sound. A GIF becomes an MP4.
- **Sound:** becomes MP3, M4A, WAV, AIFF, FLAC or CAF, from a sound file or from a video.
- **Documents:** a Word file (DOCX) becomes a PDF with its own layout: pictures, tables, headers and
  footers, footnotes, page size and links. Charts, SmartArt and WordArt don't carry over. TXT, RTF, DOC,
  DOCX and ODT become each other. A PDF becomes JPG, PNG or text, scanned pages too.
- **Office files:** PowerPoint, Excel, Keynote, Pages and Numbers become a PDF of what Quick Look shows,
  without opening any of those apps. CSV and XLSX become each other.
- **Markdown** becomes HTML, PDF or DOCX. Raw HTML in it is shown as text, never run, and nothing is fetched.
- **Text from pictures and recordings:** a picture becomes `.txt` (text recognition), a recording or video
  becomes `.txt`, `.srt` or `.vtt` (`talk+de.srt` names the spoken language; recordings need macOS 26).

<p align="center"><img src="docs/images/word-to-pdf.webp" width="420" alt="Page 4 of a Word test document as Rewarp's PDF: header, chart, table with captions and footer page number"></p>

## Wishes in the name

Write what you want into the name, before or after the ending. They can be combined
(`evening+1080p+5mb.mp4`) and disappear from the name once the file is done.

| Name | What happens |
|---|---|
| `holiday+min.jpg` | Much smaller, the same look |
| `evening+5mb.mp4` | At most 5 MB (any number, in kb, mb or gb; `evening.5mb.mp4` works too) |
| `evening+1080p.mp4` | The short side gets 1080 pixels (`+4k` works too) |
| `cup+nobg.png` | Cuts out the person, animal or thing in front |
| `bay+nometa.jpg` | Takes out place, camera and date |

## Changed your mind?

Rename the file back, or press Undo in the menu. Originals are kept for 30 days (7, 90 days or forever
in the settings). Converting a converted file again starts from the first original, so quality never
drops twice. If something can't work, the file stays as it was and Rewarp says why in one sentence.

## Private by design

Everything happens on your Mac: no account, no upload, no server, no analytics. Rewarp goes online
only to ask this repository's GitHub Releases once a day whether there's a newer version (you can
switch that off in the settings), and, if you agree, to download Apple's own speech or translation
models once per language, after you click Download. Your files never leave your Mac.

## Install

1. Download `Rewarp.dmg` from the [latest release](https://github.com/KorelUyar/rewarp/releases/latest),
   open it and drag Rewarp onto Applications. Needs macOS 14 or later; built for Apple silicon and Intel.
2. Open it. macOS says it can't check the app: Rewarp is signed, but not notarised by Apple. Click Done.
3. In System Settings → Privacy & Security, scroll to Security and choose **Open Anyway**. After that
   it opens like any other app.
4. The first start lets you try a rename right in the window, then asks which folders to watch
   (Desktop, Downloads, Documents). macOS asks you once for each.

Finder normally asks whether you really want to change an ending. Rewarp's first start offers a
switch that turns that question off; it's your choice.

## Build it yourself

Needs the Xcode Command Line Tools with the macOS 26.5 SDK.

```sh
scripts/build-vendor.sh      # once: builds LAME and libwebp from their official sources, pinned by SHA-256
scripts/dev.sh test          # the tests (Swift Testing needs Xcode)
scripts/build-app.sh         # dist/Rewarp.app and dist/Rewarp.zip
scripts/make-dmg.sh          # optional: dist/Rewarp.dmg, the install window (needs: pip install dmgbuild)
```

A build of your own is signed ad hoc, so it runs on your Mac only. `REWARP_ARCHS=arm64` builds for
Apple silicon only; `REWARP_SIGN=<program>` signs with your own tool. Your build has the updater off
unless you set `REWARP_UPDATE_REPO=<owner/repo>`.

How it's put together:

- `Sources/RewarpCore`: all the file work, no UI, so all of it is tested without a screen. A conversion
  always clones the original, converts in a scratch folder, saves a record, swaps the file in
  atomically and checks what was swapped out.
- `Sources/Rewarp`: the menu bar app (SwiftUI + AppKit).
- `Sources/rewarp-cli`: a development tool that runs the engine on a folder.
- `Tests/RewarpTests`: the engine's tests, including hostile files.

## Contributing

Bug reports and pull requests are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md). For a security
problem, please read [SECURITY.md](SECURITY.md) first.

## Licence

MIT, see [LICENSE](LICENSE). Bundled parts keep their own licences (LAME, libwebp, Carlito, Caladea,
one Unsplash photo), listed in [Resources/Licenses.txt](Resources/Licenses.txt). The photos in
`docs/images/rename.png` are from Unsplash (Unsplash License).
