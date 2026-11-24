import Foundation
import XCTest

/// Runs `ci/check-ads.py`: no ATT / IDFA / tracking string, the ad SDK only in two files, banners only on
/// History, Routes, Plan and the summary, NPA + TFUA + location opt-out set, IDs and SKAdNetwork lists agree,
/// the Remove Ads StoreKit product and scheme reference, and a privacy manifest that matches the App Privacy answers (no tracking; linked ad identifiers and Coarse Location; diagnostics not linked).
final class AdsConfigTests: XCTestCase {
    func testAdsAndPrivacyGuardRails() throws {
#if os(macOS) || os(Linux)
        let (status, output) = try Self.runCheck([])
        XCTAssertEqual(status, 0, "check-ads.py failed:\n\(output)")
        XCTAssertTrue(output.contains("check-ads: OK"), output)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-ads.py (plain, --release and --self-test)")
#endif
    }

    /// Release builds use Ghost Lap's real AdMob IDs; DEBUG keeps Google's test banner.
    func testReleaseIDsAreRealAndDebugKeepsTheTestBanner() throws {
#if os(macOS) || os(Linux)
        let (status, output) = try Self.runCheck(["--release"])
        XCTAssertEqual(status, 0, "check-ads.py --release failed:\n\(output)")
        XCTAssertTrue(output.contains("release IDs verified"), output)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-ads.py (plain, --release and --self-test)")
#endif
    }

    /// Our SwiftData `AppStore` shadows StoreKit's (503be8e failed on `AppStore.sync()`): the scanner must catch it.
    func testStoreKitNameCollisionScannerSelfTest() throws {
#if os(macOS) || os(Linux)
        let (status, output) = try Self.runCheck(["--self-test"])
        XCTAssertEqual(status, 0, "check-ads.py --self-test failed:\n\(output)")
        XCTAssertTrue(output.contains("--self-test: OK"), output)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-ads.py (plain, --release and --self-test)")
#endif
    }

#if os(macOS) || os(Linux)
    private static func runCheck(_ args: [String]) throws -> (Int32, String) {
        let repo = try repoRoot()
        let script = repo.appendingPathComponent("ci/check-ads.py")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: script.path), "missing \(script.path)")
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
