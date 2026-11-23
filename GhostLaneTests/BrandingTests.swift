import Foundation
import XCTest
@testable import GhostLane

/// The app's user-facing name is "Ghost Lap" (the App Store name Ghost Lane was taken). Internal identifiers
/// (bundle ID com.ghostlane.mini, the GhostLane target/module, the store and schema names) keep the old
/// spelling on purpose. This runs `ci/check-branding.py` (repo scan and the checker's own self-test) and
/// spot-checks spoken and on-screen copy that lives in pure logic.
final class BrandingTests: XCTestCase {
    func testNoOldNameInUserFacingStrings() throws {
#if os(macOS) || os(Linux)
        let (status, output) = try Self.runCheck([])
        XCTAssertEqual(status, 0, "check-branding.py failed:\n\(output)")
        XCTAssertTrue(output.contains("check-branding: OK"), output)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-branding.py and --self-test")
#endif
    }

    func testBrandingCheckerCatchesTheOldName() throws {
#if os(macOS) || os(Linux)
        let (status, output) = try Self.runCheck(["--self-test"])
        XCTAssertEqual(status, 0, "check-branding.py --self-test failed:\n\(output)")
        XCTAssertTrue(output.contains("--self-test: OK"), output)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-branding.py and --self-test")
#endif
    }

    func testSpokenAndOnScreenCopyUsesGhostLap() {
        let copy = [
            ReportIntentSpeech.notReadyMessage,
            LocationAccessPolicy.openAppNote,
            SegmentCopy.explanation(for: .drive),
            StoreRecoveryPolicy.bannerText,
            NotCountedReason.paused.detail,
        ]
        for text in copy {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("Ghost Lane"), text)
            XCTAssertTrue(text.contains("Ghost Lap"), text)
        }
    }

#if os(macOS) || os(Linux)
    private static func runCheck(_ args: [String]) throws -> (Int32, String) {
        let repo = try repoRoot()
        let script = repo.appendingPathComponent("ci/check-branding.py")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: script.path),
                      "missing branding check script at \(script.path)")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [script.path] + args
        proc.currentDirectoryURL = repo
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
#endif

#if os(macOS) || os(Linux)
    private static func repoRoot() throws -> URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<8 {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) {
                return url
            }
        }
        var cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<8 {
            if FileManager.default.fileExists(atPath: cwd.appendingPathComponent(".git").path) {
                return cwd
            }
            cwd.deleteLastPathComponent()
        }
        struct MissingRepo: Error {}
        throw MissingRepo()
    }
#endif
}
