import Foundation
import XCTest

/// Runs `ci/check-ads.py`: no ATT / IDFA / tracking string, the ad SDK only in two files, banners only on
/// History, Routes, Plan and the summary, NPA + TFUA + location opt-out set, IDs and SKAdNetwork lists agree,
/// the Remove Ads StoreKit product and scheme reference, and a privacy manifest with no tracking or location.
final class AdsConfigTests: XCTestCase {
    func testAdsAndPrivacyGuardRails() throws {
        let (status, output) = try Self.runCheck([])
        XCTAssertEqual(status, 0, "check-ads.py failed:\n\(output)")
        XCTAssertTrue(output.contains("check-ads: OK"), output)
    }

    /// Release builds use Ghost Lap's real AdMob IDs; DEBUG keeps Google's test banner.
    func testReleaseIDsAreRealAndDebugKeepsTheTestBanner() throws {
        let (status, output) = try Self.runCheck(["--release"])
        XCTAssertEqual(status, 0, "check-ads.py --release failed:\n\(output)")
        XCTAssertTrue(output.contains("release IDs verified"), output)
    }

    /// Our SwiftData `AppStore` shadows StoreKit's (503be8e failed on `AppStore.sync()`): the scanner must catch it.
    func testStoreKitNameCollisionScannerSelfTest() throws {
        let (status, output) = try Self.runCheck(["--self-test"])
        XCTAssertEqual(status, 0, "check-ads.py --self-test failed:\n\(output)")
        XCTAssertTrue(output.contains("--self-test: OK"), output)
    }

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
}
