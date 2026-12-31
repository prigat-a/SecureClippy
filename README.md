# Secure Clipboard

A small, lightweight clipboard history app for Apple Silicon Macs. It keeps the text and images you copy, including screenshots. History is locked behind Touch ID and is only ever kept encrypted in memory.

[![Build](https://github.com/prigat-a/SecureClippy/actions/workflows/build.yml/badge.svg)](https://github.com/prigat-a/SecureClippy/actions/workflows/build.yml)
[![Latest release](https://img.shields.io/github/v/release/prigat-a/SecureClippy)](https://github.com/prigat-a/SecureClippy/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

> [!WARNING]
> **Disclaimer: I'm a vibecoder, not a security expert.** This app was built with the help of AI tools and has not been professionally audited. It is provided as-is, without any warranty (see [LICENSE](LICENSE)). **If you use it, you do so at your own risk and are responsible for any consequences**, including for any sensitive data you copy while it's running.

[![Watch the SecureClippy promo video](docs/promo-poster.jpg)](https://prigat-a.github.io/SecureClippy/#video)

## ⬇️ Download

**[Download the latest version for Mac](https://github.com/prigat-a/SecureClippy/releases/latest/download/SecureClipboard.zip)** (Apple Silicon, macOS 12+). The [landing page](https://prigat-a.github.io/SecureClippy/) has install steps.

Every change to the app on `main` is built and published automatically as a new [release](https://github.com/prigat-a/SecureClippy/releases), so that link always gets the newest build.

Releases after 1.0.2 include a signed record of how they were built. To check that your download was built by this repository, and not changed since, use the [GitHub CLI](https://cli.github.com):

```bash
gh attestation verify SecureClipboard.zip --repo prigat-a/SecureClippy
```

## 🙏 Help wanted

A clipboard manager sees everything you copy, so it should be checked by more eyes than mine. If you know Swift, macOS or security, I'd really appreciate your help:

- **Review the code**, especially the encryption in [ClipboardManager.swift](SecureClipboard/ClipboardManager.swift) and the unlock flow in [AuthenticationManager.swift](SecureClipboard/AuthenticationManager.swift)
- **Test it** on your Mac and macOS version, and with your password manager
- **Report problems** by [opening an issue](../../issues). Please report security issues privately via [GitHub security advisories](../../security/advisories/new) rather than in a public issue
- **Send fixes** as pull requests; [CONTRIBUTING.md](CONTRIBUTING.md) explains how to build and test

Any feedback, big or small, is welcome. Thank you!

## Features

- Lives in the **menu bar**, with no window and no Dock icon
- Click the icon, or press **⌘⇧V** in any app, for a dropdown of your history; pick an entry to paste it
- Keeps **text and images**; images show a thumbnail and their size, and paste back at full quality
- Clear-all and manual lock
- Unlock with Touch ID, or the account password if Touch ID isn't available
- Every entry encrypted with AES-256-GCM; it's decrypted only to show or copy it
- While locked, the key to read the history isn't in the app's memory; the Secure Enclave releases it only after Touch ID or your password
- Skips items that password managers mark as concealed or transient
- Locks itself after a period of inactivity you choose (default 5 minutes), and whenever the screen locks or the Mac sleeps
- Entries expire after 24 hours; history is capped at 200 items
- Native arm64 build, ~300 KB binary, ~0% CPU when idle

## Requirements

- Apple Silicon Mac (arm64)
- macOS 12.0 or later
- Xcode or the Xcode Command Line Tools (Swift 5.9+)

## Building and running

```bash
git clone https://github.com/prigat-a/SecureClippy.git
cd SecureClippy
swift build -c release --arch arm64
```

```bash
.build/arm64-apple-macosx/release/SecureClipboard
```

For development, `swift run` builds and launches the debug build.

To package it as a double-clickable `Secure Clipboard.app` in this folder:

```bash
./build-app.sh
```

## Using it

Secure Clipboard lives in the menu bar as a clipboard icon. Click it, or press **⌘⇧V** in any app to open the same menu next to the mouse pointer. If the history is locked, Touch ID (or your password) unlocks it first.

- The 10 newest entries are listed directly; older ones are grouped in submenus (11 – 20, 21 – 30, …)
- Click an entry, or press its number (**1–9**, **0** for the tenth) while the menu is open, to paste it
- **↑ / ↓** and **↩** work too; **esc** closes the menu
- The menu also has **Clear History**, **Lock Now** and **Quit**
- **Require Touch ID After** sets how long the history stays unlocked while you're not using it: immediately (every time), 1, 5 or 15 minutes, 1 hour, or only when the Mac locks or sleeps. The default is 5 minutes, and your choice is remembered

Pasting into the other app requires **Accessibility** permission. macOS asks for it the first time. Turn on Secure Clipboard in System Settings → Privacy & Security → Accessibility. Until then, picking an entry just copies it, and you press ⌘V yourself.

Because `build-app.sh` signs ad-hoc, macOS treats every rebuild as a new app. After rebuilding, remove the old Accessibility entry and turn the new one on.

## How it works

- The pasteboard's `changeCount` is checked every 0.5 s. Contents are only read when it changes, and the timer has tolerance so macOS can batch its wakeups.
- Each new entry (text, or an image as PNG plus a small thumbnail) is sealed with AES-256-GCM under its own single-use key, derived (X25519, HKDF) from a public key. So copying can be recorded while the app is locked without the app being able to read it back. A SHA-256 digest, used to skip duplicates, is sealed the same way.
- The matching private key is encrypted to a Secure Enclave key made at each launch, which the Enclave only uses after Touch ID or your password. Unlocking puts the private key in memory; locking drops it.
- The app is signed with the hardened runtime, which restricts other processes from attaching to it or injecting code.
- The app writes none of the history to disk, only your lock-time setting. Quitting the app throws away the key and the whole history.
- Copying continues to be recorded while the app is locked (that's the point of a clipboard manager), but entries can't be viewed until you unlock.
- Failed-attempt limits and lockout are handled by macOS's LocalAuthentication.

## Security checks

Automatic, on GitHub:

- **Dependencies:** the app uses only Apple's own frameworks, no third-party libraries. Dependabot watches the GitHub Actions used to build it.
- **Secrets:** GitHub scans the repository for known kinds of leaked keys and tokens, and blocks pushes that contain them.
- **App code:** [CodeQL](https://codeql.github.com)'s security rules scan the Swift code on every change; any finding fails the check.
- **Build workflows:** CodeQL scans them on every change and once a week. The actions they use are pinned to exact commits.
- **Changes to `main`:** need a pull request and a passing build.
- **Downloads:** releases after 1.0.2 carry a signed record of the commit and workflow that built them.

Run by hand:

- **Git history and workflows:** scanned with [gitleaks](https://github.com/gitleaks/gitleaks) and [zizmor](https://github.com/zizmorcore/zizmor). You can run both yourself:

```bash
gitleaks git .
```

```bash
zizmor .github/workflows
```

These tools look for known kinds of mistakes. They don't replace a professional audit, which this app hasn't had.

## Limitations

- While the history is unlocked, the key is in the app's memory, so an attacker who can read that memory (for example with root access) can read the history. A key taken this way also opens entries recorded later, until the app is restarted.
- While locked, the number, times, types and sizes of entries aren't hidden, only their contents.
- The newest copied item is also on the macOS clipboard itself, which this app doesn't encrypt.
- macOS can move any app's memory to disk (swap, hibernation). The app doesn't prevent that.
- Without a working Secure Enclave, nothing is recorded.
- Decrypted text and thumbnails shown in the UI are normal Swift and AppKit objects and can't be reliably wiped from memory.
- Files copied in Finder aren't recorded, only their names.
- When an app copies both text and a picture of it (Word, Excel), only the text is kept.
- Images over 50 MB are skipped, and the oldest images are dropped once they total more than 200 MB, because everything is kept in memory.

## License

[MIT](LICENSE)
