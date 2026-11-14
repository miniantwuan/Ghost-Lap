import Foundation
import XCTest

/// Xcode failed 3426649 when `@ViewBuilder` was attached twice and when a
/// `var …: some View` if/else body lost its `@ViewBuilder`. Linux cannot
/// compile SwiftUI, so this runs `ci/check-swiftui-attributes.py`.
final class SwiftUIAttributesTests: XCTestCase {
    func testNoDuplicateOrMissingViewBuilderAttributes() throws {
#if os(macOS) || os(Linux)
        let repo = try Self.repoRoot()
        let script = repo.appendingPathComponent("ci/check-swiftui-attributes.py")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: script.path),
                      "missing SwiftUI attribute check script at \(script.path)")

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [script.path]
        proc.currentDirectoryURL = repo
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        let stdout = Self.read(outPipe)
        let stderr = Self.read(errPipe)
        XCTAssertEqual(proc.terminationStatus, 0,
                       "check-swiftui-attributes.py failed (exit \(proc.terminationStatus)):\n\(stdout)\n\(stderr)")
        XCTAssertTrue(stdout.contains("no duplicate result-builder attributes"), stdout)
        XCTAssertTrue(stdout.contains("no unannotated if/switch"), stdout)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-swiftui-attributes.py")
#endif
    }

#if os(macOS) || os(Linux)
    private static func read(_ pipe: Pipe) -> String {
        String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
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
