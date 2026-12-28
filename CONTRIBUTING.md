# Contributing to Unparcel

Unparcel is an offline macOS archive extractor. Please keep the common workflow simple, preserve the sandbox, and explain any new permission or dependency in your proposed change.

## Report a problem

Include the Unparcel version, macOS version, Mac architecture, archive format, steps to reproduce and the exact error. For a multipart archive, include the numbering pattern and which part you opened. For encrypted archives, say whether filenames are encrypted.

Replace personal filenames and paths with examples. Keep real archives, passwords, signing credentials and private logs out of public issues. For security concerns, see [SECURITY.md](SECURITY.md).

## Work on a change

1. Start a branch from `main`. Use a Mac with Xcode and its command-line tools selected.
2. Run `make build` to create `dist/Unparcel.app`. You can launch it from Finder without changing your default apps.
3. For extraction changes, create a small, synthetic example in [Tests/fixtures.py](Tests/fixtures.py) and add assertions to [Tests/Runner.swift](Tests/Runner.swift). Use [Tests/Queue.swift](Tests/Queue.swift) for selection, cancellation and queue behavior.
4. Run `make test` and `git diff --check`. The tests run natively and also run the Intel extractor under Rosetta when available. For changes to the packaging scripts, run `make package`.
5. Describe the behavior you changed, the cases you tested, and any checks you could not run. Include a screenshot for visible changes.

For an extraction failure, check that the original archive and existing files are unchanged and that no partial output remains. For Finder or folder-access changes, try both a drop into the app and **Open With** in Finder.
