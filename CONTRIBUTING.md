# Contributing to Rewarp

Thanks for helping. A few things make it easy to say yes:

- **One change per pull request**, with a sentence on what a person notices.
- **Tests for the engine.** Anything in `Sources/RewarpCore` gets a test in `Tests/RewarpTests`;
  `scripts/dev.sh test` must pass. For a new format, add a small sample file you made yourself
  (no files from other people, no personal data in metadata).
- **Never lose a file.** The engine's order doesn't change: clone the original, convert in scratch,
  save the record, swap atomically, check what was swapped out. A conversion that can't work leaves
  the file as it was and says why in one sentence.
- **Nothing leaves the Mac.** No network calls besides the update check, no analytics.
- **UI:** read [DESIGN.md](DESIGN.md) first. Nothing moves at rest; Reduce Motion only fades.
- **Words:** English and German live in `Resources/*.lproj`; add both or mark the German line for help.

Bugs: open an issue with your macOS version, the file type (a sample if you can share it) and the
name you typed.
