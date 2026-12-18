# Rewarp
Mac menu bar app: rename a file's ending in Finder and the file converts.
- UI: read DESIGN.md first.
- `RewarpCore` does all file work and has no UI; `Rewarp` is the app; `rewarp-cli` is for development.
- Build `scripts/build-app.sh` (`REWARP_ARCHS=arm64` for this Mac only), test `scripts/dev.sh test`.
- Order that must not change (Engine): clone the original → convert in scratch → save the record → swap atomically → check what was swapped out.
- `REWARP_DEMO_FOLDER=<dir>` watches only that folder. It is written to the app's preferences: `defaults delete com.koreluyar.rewarp` afterwards.
- Recording hooks exist only in `REWARP_DEV=1` builds; `scripts/release.sh` refuses such a build.
- Word to PDF: `Word/WordDocument.swift` writes HTML, `Word/PagePrinter.swift` lays it out in WebKit, one column per sheet, and draws each sheet into the PDF. After a change, look at the pages of the test files, not only at the tests. `REWARP_FONTS=Vendor/fonts` for the dev tool.
- Local notes that are not for the public repo go in `CLAUDE.local.md` (gitignored).
