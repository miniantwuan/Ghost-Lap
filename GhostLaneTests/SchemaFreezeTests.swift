import Foundation
import XCTest

/// Source-level checks that `GhostLaneSchemaV1` is a frozen snapshot of the models
/// shipped at `fbd2c82`, `GhostLaneSchemaV2` at `63241c6`, and `GhostLaneSchemaV3` at
/// `88d0ef6`. SwiftData cannot open a store on Linux, so these are not
/// store-open tests — they run the `ci/check-schema-v*.py` scripts against `git show`.
final class SchemaFreezeTests: XCTestCase {
    func testV1ModelsMatchShippedFbd2c82() throws {
#if os(macOS) || os(Linux)
        let repo = try Self.repoRoot()
        let script = repo.appendingPathComponent("ci/check-schema-v1.py")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: script.path),
                      "missing schema check script at \(script.path)")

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
                       "check-schema-v1.py failed (exit \(proc.terminationStatus)):\n\(stdout)\n\(stderr)")
        XCTAssertTrue(stdout.contains("V1 matches fbd2c82"), stdout)
        XCTAssertTrue(stdout.contains("store-open was not exercised"), stdout)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-schema-v1…v5.py")
#endif
    }

    func testV2ModelsMatchShipped63241c6() throws {
#if os(macOS) || os(Linux)
        let repo = try Self.repoRoot()
        let script = repo.appendingPathComponent("ci/check-schema-v2.py")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: script.path),
                      "missing schema check script at \(script.path)")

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
                       "check-schema-v2.py failed (exit \(proc.terminationStatus)):\n\(stdout)\n\(stderr)")
        XCTAssertTrue(stdout.contains("V2 matches 63241c6"), stdout)
        XCTAssertTrue(stdout.contains("store-open was not exercised"), stdout)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-schema-v1…v5.py")
#endif
    }

    func testV3ModelsMatchShipped88d0ef6() throws {
#if os(macOS) || os(Linux)
        let repo = try Self.repoRoot()
        let script = repo.appendingPathComponent("ci/check-schema-v3.py")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: script.path),
                      "missing schema check script at \(script.path)")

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
                       "check-schema-v3.py failed (exit \(proc.terminationStatus)):\n\(stdout)\n\(stderr)")
        XCTAssertTrue(stdout.contains("V3 matches 88d0ef6"), stdout)
        XCTAssertTrue(stdout.contains("store-open was not exercised"), stdout)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-schema-v1…v5.py")
#endif
    }

    func testV4ModelsMatchShipped870043b() throws {
#if os(macOS) || os(Linux)
        let repo = try Self.repoRoot()
        let script = repo.appendingPathComponent("ci/check-schema-v4.py")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: script.path),
                      "missing schema check script at \(script.path)")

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
                       "check-schema-v4.py failed (exit \(proc.terminationStatus)):\n\(stdout)\n\(stderr)")
        XCTAssertTrue(stdout.contains("V4 matches 870043b"), stdout)
        XCTAssertTrue(stdout.contains("store-open was not exercised"), stdout)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-schema-v1…v5.py")
#endif
    }

    func testV5ModelsMatchShippedDc3d407() throws {
#if os(macOS) || os(Linux)
        let repo = try Self.repoRoot()
        let script = repo.appendingPathComponent("ci/check-schema-v5.py")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: script.path),
                      "missing schema check script at \(script.path)")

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
                       "check-schema-v5.py failed (exit \(proc.terminationStatus)):\n\(stdout)\n\(stderr)")
        XCTAssertTrue(stdout.contains("V5 matches dc3d407"), stdout)
        XCTAssertTrue(stdout.contains("store-open was not exercised"), stdout)
#else
        throw XCTSkip("Foundation.Process is not in the iOS SDK; runs as a Codemagic step: python3 ci/check-schema-v1…v5.py")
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
            let git = url.appendingPathComponent(".git")
            if FileManager.default.fileExists(atPath: git.path) {
                return url
            }
        }
        var cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<8 {
            let git = cwd.appendingPathComponent(".git")
            if FileManager.default.fileExists(atPath: git.path) {
                return cwd
            }
            cwd.deleteLastPathComponent()
        }
        struct MissingRepo: Error {}
        throw MissingRepo()
    }
#endif
}
