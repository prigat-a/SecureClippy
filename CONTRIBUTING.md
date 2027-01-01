# Contributing

Thanks for helping. Secure Clipboard sees everything you copy, so reviews and testing matter as much as code.

## Reporting a security issue

Please don't open a public issue. Report it privately through [GitHub security advisories](https://github.com/prigat-a/SecureClippy/security/advisories/new).

## Reporting a bug

Open an issue with the **Bug report** template and include your Mac model, macOS version, the app version (from the release you downloaded or the commit you built), and the steps to reproduce.

## Building

Requires an Apple Silicon Mac, macOS 12 or later, and Xcode or the Command Line Tools (Swift 5.9+).

```bash
swift build -c release --arch arm64   # release binary
swift run                             # debug build, launched
swift test                            # unit tests; needs full Xcode
./build-app.sh                        # "Secure Clipboard.app" in this folder
```

`swift test` needs the full Xcode, because the Command Line Tools alone don't include XCTest. On every pull request, CI runs the tests, builds the release binary, checks the app bundle's signature and that the app starts, and scans the Swift code with CodeQL.

## Pull requests

- Keep each pull request to one change, and describe what you tested and on which macOS version.
- Code that touches encryption (`Vault.swift`, `ClipboardManager.swift`) or unlocking (`AuthenticationManager.swift`) needs extra care: explain why the change is safe.
- No clipboard content should ever be written to disk. The only saved setting is the lock time.
