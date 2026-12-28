# Unparcel

Unparcel extracts ZIP, RAR, 7z, TAR and other archives on macOS 13 and later. One universal app runs on Apple silicon and Intel. It works offline using libraries included with macOS, with no ads, accounts, telemetry or update service.

<img src="Docs/Unparcel.png" width="464" alt="Unparcel with a drop area, a Choose Archives button, destination picker, and Show in Finder checkbox">

## Get started

To build from a checkout, install Xcode, select its command-line tools and run the following from the repository root.

```sh
make build
```

1. Copy `dist/Unparcel.app` into Applications and launch it. If you already have an app ZIP, extract it first and copy the app inside.
2. Drop one or more archives into the window, click **Choose Archives**, or press **⌘O**. You can also use Finder’s **Open With** menu.
3. By default, Unparcel creates a folder beside each archive. If macOS asks for access, choose that enclosing folder or pick another destination. To always extract to one place, use **Extract to → Choose Folder**.

Unparcel leaves the original archive in place. If a folder already exists, the next one gets a number, such as `Photos 2`. An archive containing just a matching top-level folder becomes `Photos` instead of `Photos/Photos`.

**Show in Finder** selects the results without opening any extracted file. When launched with archives from Finder, Unparcel quits after successfully revealing the results. Clear the checkbox to stay in the results window. Cancel stops the current extraction and clears the queue. Completed folders are kept.

### Open a multipart archive

Keep all parts in the same folder with their original names. Drag **any one part** into Unparcel, or use **Choose Archives**. Selecting several parts of the same set queues it once. For example, opening `Trip.part2.rar` with the full set present extracts the contents of all parts into `Trip`.

| Format | Example files |
| --- | --- |
| Numbered RAR4 or RAR5 | `Trip.part1.rar`, `Trip.part2.rar`, … or `Trip.part01.rar`, `Trip.part02.rar`, … |
| Classic RAR | `Trip.rar`, `Trip.r00`, `Trip.r01`, … |
| Split 7z | `Trip.7z.001`, `Trip.7z.002`, … |

If macOS asks, select the folder containing the parts so Unparcel can read the rest. You may see this prompt even when extracting to a different folder. Unparcel reads across the parts directly. If a part is missing, add the named part and try again. The normal RAR default covers `.part1.rar`. For numeric extensions such as `.001`, use the picker or drop area so unrelated numbered files keep their own associations.

### Set or change defaults

Open **File Types** in the top-right corner or press **⌘,**. Click **Set Default** beside each format you want to associate with Unparcel. Approve any macOS confirmation.

To change a default through Finder, select an archive, press **⌘I**, expand **Open with**, select an app, and click **Change All**. Repeat for each format. This is also how to switch back.

## Formats and compatibility

| Family | Extensions |
| --- | --- |
| ZIP, including supported password-protected ZIPs | `.zip` |
| RAR4, RAR5 and multipart sets | `.rar`, `.partN.rar`, `.r00` and later volumes |
| 7-Zip, including common AES-encrypted archives | `.7z`, `.7z.001` and later volumes |
| TAR and compressed TAR | `.tar`, `.tar.gz`, `.tgz`, `.tar.bz2`, `.tbz`, `.tbz2`, `.tar.xz`, `.txz`, `.tar.Z`, `.tar.lzma` |
| Single compressed files | `.gz`, `.bz2`, `.xz`, `.lzma`, `.Z` |
| Other archives | `.cpio`, `.cab`, `.lha`, `.lzh`, `.xar` |

For password-protected 7z files, enter the password when prompted. The app uses Apple’s CommonCrypto library and checks decoded data against archive CRCs. It supports common AES-encrypted 7z streams, including LZMA/LZMA2, solid blocks and encrypted filenames. Complex multi-input codecs such as BCJ2, encrypted streams without usable checksums, and unusually large encrypted headers or key derivation settings may be rejected.

Support depends on the codecs in the installed version of macOS. Encrypted RAR files, some solid RAR variants, split ZIP files and self-extracting executables are unsupported. ZIPs need an intact central directory. For compressed TAR files, keep the full extension. Use a tool designed to restore metadata when working with software bundles or backups that need links, resource forks, ACLs or executable permissions.

## Privacy and safeguards

- The app runs in the macOS App Sandbox. The [entitlements](Resources/Unparcel.entitlements) allow user-selected files and saved folder permissions. They include no incoming or outgoing network access. Unparcel never invokes an external extractor. If you choose a cloud-synced folder, your existing sync service can still transfer files.
- Unparcel stores the Finder preference, a fixed destination if chosen, and up to 12 remembered folder permissions locally. You can uncheck **Remember access to this folder** or use **Unparcel → Forget Folder Access** to clear saved permissions. ZIP and 7z passwords stay in memory for the current attempt.
- Extraction uses a private staging directory, rejects absolute paths, parent traversal, links, special files and duplicate file paths, and writes files without executable bits. It requests macOS quarantine and carries existing quarantine information onto output. An exclusive rename publishes a finished result. Errors and cancellations trigger cleanup. A crash or forced quit can leave a hidden `.unparcel-…` folder.
- Each archive is limited to 1,024 parts, 64 GiB of expanded file data, 100,000 entries, 100,000 created directories and 64 path components. Unparcel checks free space periodically with a 128 MiB reserve. These checks do not bound all CPU or memory use by the system decoder.
- Extraction does not establish whether the contents are trustworthy. Keep macOS updated and check unfamiliar files before opening them.

## Build and test locally

Use a Mac with Xcode and its command-line tools selected. The build uses Swift, AppKit, SwiftUI and the system libarchive. The test fixtures use the standard Python 3 library and macOS command-line utilities. No package manager or network access is required.

```sh
make build
make test
make package
```

- `make build` generates the artwork, builds both architectures, combines them with `lipo`, and signs `dist/Unparcel.app` locally with the hardened runtime and sandbox entitlements.
- `make test` builds both extraction test executables. It runs the native one and runs the Intel version through Rosetta when available on Apple silicon. It also tests the app’s queue. The multipart RAR4 and RAR5 fixtures use stored entries. The 7z tests include encrypted filenames, split solid data, wrong passwords, and checksums. The ZIP tests include legacy and AES encryption. Tests cover invalid paths, links, damaged data, cancellation, collisions, Unicode, quarantine, limits, and cleanup.
- `make package` rebuilds, tests, and produces separate universal app and source ZIPs with checksums in `dist`.

The local build uses an ad hoc signature. It has no Developer ID signature or Apple notarization. For public binary distribution, use your own bundle identifier, sign with Developer ID Application and the supplied entitlements, notarize with Apple, and staple the ticket before packaging. Downloaded, unnotarized builds may be blocked by Gatekeeper. Anyone with Xcode can build the source locally.

## Source guide

- [Sources/Extraction.swift](Sources/Extraction.swift) handles decoding and file writes. [Sources/Archive.h](Sources/Archive.h) declares the subset of libarchive functions used by Swift.
- [Sources/Volumes.swift](Sources/Volumes.swift) groups sibling parts. [Sources/RARVolumes.swift](Sources/RARVolumes.swift) checks RAR volume boundaries and [Sources/ArchiveInput.swift](Sources/ArchiveInput.swift) provides seekable input.
- [Sources/SevenZip.swift](Sources/SevenZip.swift), [SevenZipAES.swift](Sources/SevenZipAES.swift) and [SevenZipChecks.swift](Sources/SevenZipChecks.swift) handle password-protected 7z streams and verification.
- [Sources/Formats.swift](Sources/Formats.swift) defines the extension and Finder type mappings used by the app and its generated manifest.
- [Sources/AppModel.swift](Sources/AppModel.swift) handles the queue, password prompts, and result state. [Sources/FolderAccess.swift](Sources/FolderAccess.swift) handles folder permissions.
- [Scripts/Artwork.swift](Scripts/Artwork.swift) draws the icon and in-app illustration. [Tests](Tests) contains the local fixtures and checks.

## Contributing

See [Contributing](CONTRIBUTING.md) for the test workflow and how to share a reproducible archive issue. For sensitive findings, follow the [security reporting guide](SECURITY.md).

## License

[MIT](LICENSE). The system frameworks and libarchive are provided by macOS and are not bundled with Unparcel.
