import AppKit
import CryptoKit
import LocalAuthentication
import XCTest
@testable import SecureClipboard

/// Stands in for the Secure Enclave key, which needs a person at the Mac.
private struct SoftwareRootKey: RootKey {
    let key = P256.KeyAgreement.PrivateKey()
    var publicKey: P256.KeyAgreement.PublicKey { key.publicKey }
    func sharedSecret(with other: P256.KeyAgreement.PublicKey, context: LAContext) throws -> SharedSecret {
        try key.sharedSecretFromKeyAgreement(with: other)
    }
}

final class VaultTests: XCTestCase {
    private var vault: Vault!
    private var pasteboard: NSPasteboard!
    private var clipboard: ClipboardManager!

    override func setUp() {
        vault = Vault { SoftwareRootKey() }
        pasteboard = NSPasteboard.withUniqueName()
        clipboard = ClipboardManager(vault: vault, pasteboard: pasteboard)
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
    }

    private func unlock() throws {
        vault.unlock(with: try vault.lockedKey().unwrap(context: LAContext()))
    }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        clipboard.checkClipboard()
    }

    func testRecordsWhileLockedButOnlyReadsWhileUnlocked() throws {
        copy("secret")
        let item = try XCTUnwrap(clipboard.clipboardItems.first)
        XCTAssertNil(clipboard.text(of: item))

        try unlock()
        XCTAssertEqual(clipboard.text(of: item), "secret")

        vault.lock()
        XCTAssertNil(clipboard.text(of: item))
        copy("later")
        try unlock()
        XCTAssertEqual(clipboard.clipboardItems.compactMap(clipboard.text), ["later", "secret"])
    }

    func testCopyingBackFailsWhileLockedAndLeavesThePasteboardAlone() throws {
        copy("first")
        copy("second")
        let first = clipboard.clipboardItems[1]
        XCTAssertFalse(clipboard.copyToClipboard(first))
        XCTAssertEqual(pasteboard.string(forType: .string), "second")

        try unlock()
        XCTAssertTrue(clipboard.copyToClipboard(first))
        XCTAssertEqual(pasteboard.string(forType: .string), "first")
        XCTAssertEqual(clipboard.clipboardItems.first?.id, first.id)
    }

    func testDuplicates() throws {
        for text in ["a", "b", "a"] { copy(text) }
        XCTAssertEqual(clipboard.clipboardItems.count, 3, "can't be compared while locked")

        try unlock()
        clipboard.removeDuplicates()
        XCTAssertEqual(clipboard.clipboardItems.compactMap(clipboard.text), ["a", "b"])

        copy("b")
        XCTAssertEqual(clipboard.clipboardItems.compactMap(clipboard.text), ["b", "a"])
    }

    func testImages() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        clipboard.checkClipboard()

        let item = try XCTUnwrap(clipboard.clipboardItems.first)
        XCTAssertNil(clipboard.thumbnail(of: item))
        try unlock()
        XCTAssertNotNil(clipboard.thumbnail(of: item))
        XCTAssertTrue(clipboard.copyToClipboard(item))
        XCTAssertEqual(pasteboard.data(forType: .png), png)
    }

    func testAnotherVaultCantOpenIt() throws {
        try unlock()
        let other = Vault { SoftwareRootKey() }
        let sealed = try XCTUnwrap(vault.seal([Data("x".utf8)]))
        XCTAssertEqual(vault.open(sealed, part: 0), Data("x".utf8))
        other.unlock(with: try other.lockedKey().unwrap(context: LAContext()))
        XCTAssertNil(other.open(sealed, part: 0))
    }

    func testNothingIsRecordedWithoutARootKey() {
        let broken = Vault { throw VaultError.unavailable }
        let clipboard = ClipboardManager(vault: broken, pasteboard: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("secret", forType: .string)
        clipboard.checkClipboard()
        XCTAssertTrue(clipboard.clipboardItems.isEmpty)
    }

    /// The part of the real Enclave key that needs no Touch ID.
    func testEnclaveKeyCanBeCreatedAndSealedTo() throws {
        let vault = Vault()
        do { _ = try vault.lockedKey() } catch {
            throw XCTSkip("No usable Secure Enclave on this machine: \(error)")
        }
        XCTAssertNotNil(vault.seal([Data("x".utf8)]))
        XCTAssertFalse(vault.isUnlocked)
    }
}
