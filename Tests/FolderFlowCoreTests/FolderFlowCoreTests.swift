import Foundation
import XCTest
@testable import FolderFlowCore

final class FolderFlowCoreTests: XCTestCase {
    func testScannerFiltersDriveNamesAndSkipsSymlinksDeterministically() throws {
        try withTemporaryDirectory { root in
            let payload = root.appendingPathComponent("payload")
            let source = root.appendingPathComponent("source")
            try write("x", to: payload.appendingPathComponent("file.txt"))
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            let driveB = source.appendingPathComponent("Folder-20260101T120000Z-2-002.zip")
            let driveA = source.appendingPathComponent("Folder-20260101T120000Z-1-001.zip")
            let regular = source.appendingPathComponent("ordinary.zip")
            try makeZIP(from: payload, at: driveB)
            try makeZIP(from: payload, at: driveA)
            try makeZIP(from: payload, at: regular)
            try FileManager.default.createSymbolicLink(
                at: source.appendingPathComponent("Linked-20260101T120000Z-3-003.zip"),
                withDestinationURL: driveA
            )

            let driveOnly = try ArchiveScanner.scan(sourceURL: source, processAllZIPs: false)
            XCTAssertEqual(driveOnly.map(\.displayName), [driveA.lastPathComponent, driveB.lastPathComponent])
            XCTAssertTrue(driveOnly.allSatisfy(\.isGoogleDriveArchive))

            let all = try ArchiveScanner.scan(sourceURL: source, processAllZIPs: true)
            XCTAssertEqual(all.count, 3)
            XCTAssertEqual(all.filter(\.isGoogleDriveArchive).count, 2)
        }
    }

    func testReadinessRequiresAgeAndTwoStableObservations() {
        let now = Date(timeIntervalSince1970: 1_000)
        let url = URL(fileURLWithPath: "/tmp/archive.zip")
        var tracker = ArchiveReadinessTracker(minimumAge: 10)
        let original = ArchiveCandidate(
            url: url,
            size: 100,
            modificationDate: now.addingTimeInterval(-20),
            isGoogleDriveArchive: true,
            displayName: "archive.zip"
        )
        XCTAssertFalse(tracker.observe(original, at: now))
        XCTAssertTrue(tracker.observe(original, at: now))

        let changed = ArchiveCandidate(
            url: url,
            size: 101,
            modificationDate: original.modificationDate,
            isGoogleDriveArchive: true,
            displayName: "archive.zip"
        )
        XCTAssertFalse(tracker.observe(changed, at: now))
        XCTAssertTrue(tracker.observe(changed, at: now))
    }

    func testPlannerReadsRealZIPAndRejectsUnsafePaths() throws {
        try withTemporaryDirectory { root in
            let payload = root.appendingPathComponent("payload")
            let archive = root.appendingPathComponent("nested.zip")
            try write("hello", to: payload.appendingPathComponent("Top/Sub/file.txt"))
            try makeZIP(from: payload, at: archive)
            let plan = try ArchivePlanner.plan(candidate: candidate(for: archive))
            XCTAssertTrue(plan.entryPaths.contains("Top/Sub/file.txt"))
            XCTAssertEqual(plan.entryCount, plan.entryPaths.count)
        }

        for path in ["../escape.txt", "/absolute.txt", "safe\\..\\escape.txt", "bad\0name"] {
            XCTAssertThrowsError(try ArchiveEntryPathValidator.validate(path))
        }
    }

    func testMultipleArchivesMergeAndPreserveNestedHierarchy() throws {
        try withTemporaryDirectory { root in
            let first = root.appendingPathComponent("first")
            let second = root.appendingPathComponent("second")
            let archiveOne = root.appendingPathComponent("one.zip")
            let archiveTwo = root.appendingPathComponent("two.zip")
            let destination = root.appendingPathComponent("output")
            try write("a", to: first.appendingPathComponent("Folder/Sub/a.txt"))
            try write("b", to: second.appendingPathComponent("Folder/Other/b.txt"))
            try write("c", to: second.appendingPathComponent("Folder/Sub/c.txt"))
            try makeZIP(from: first, at: archiveOne)
            try makeZIP(from: second, at: archiveTwo)

            _ = try extract(archiveOne, to: destination)
            _ = try extract(archiveTwo, to: destination)
            XCTAssertEqual(try read(destination.appendingPathComponent("Folder/Sub/a.txt")), "a")
            XCTAssertEqual(try read(destination.appendingPathComponent("Folder/Other/b.txt")), "b")
            XCTAssertEqual(try read(destination.appendingPathComponent("Folder/Sub/c.txt")), "c")
            XCTAssertTrue(FileManager.default.fileExists(atPath: archiveOne.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: archiveTwo.path))
        }
    }

    func testUnderscoresCollisionsAndSymlinks() throws {
        try withTemporaryDirectory { root in
            let payload = root.appendingPathComponent("payload")
            let archive = root.appendingPathComponent("fixture.zip")
            let destination = root.appendingPathComponent("output")
            try write("new", to: payload.appendingPathComponent("Top_Folder/Sub_Dir/report_file.txt"))
            try FileManager.default.createSymbolicLink(
                at: payload.appendingPathComponent("Top_Folder/Sub_Dir/link_file.txt"),
                withDestinationURL: payload.appendingPathComponent("Top_Folder/Sub_Dir/report_file.txt")
            )
            try write("old", to: destination.appendingPathComponent("TopFolder/SubDir/reportfile.txt"))
            try makeZIP(from: payload, at: archive, preserveSymlinks: true)

            let result = try extract(archive, to: destination, removeUnderscores: true)
            XCTAssertEqual(try read(destination.appendingPathComponent("TopFolder/SubDir/reportfile.txt")), "old")
            XCTAssertEqual(try read(destination.appendingPathComponent("TopFolder/SubDir/reportfile 2.txt")), "new")
            XCTAssertEqual(result.collisionCount, 1)
            XCTAssertEqual(result.skippedSymlinkCount, 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("TopFolder/SubDir/linkfile.txt").path))
        }
    }

    func testFailureRollsBackCreatedFiles() throws {
        try withTemporaryDirectory { root in
            let payload = root.appendingPathComponent("payload")
            let archive = root.appendingPathComponent("fixture.zip")
            let destination = root.appendingPathComponent("output")
            let outside = root.appendingPathComponent("outside")
            try write("created first", to: payload.appendingPathComponent("a-good.txt"))
            try write("blocked", to: payload.appendingPathComponent("z-blocked/file.txt"))
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                at: destination.appendingPathComponent("z-blocked"),
                withDestinationURL: outside
            )
            try makeZIP(from: payload, at: archive)

            XCTAssertThrowsError(try extract(archive, to: destination))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("a-good.txt").path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent("z-blocked").path))
        }
    }
}

private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    try body(url)
}

private func write(_ contents: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(contents.utf8).write(to: url)
}

private func read(_ url: URL) throws -> String {
    try String(contentsOf: url, encoding: .utf8)
}

private func makeZIP(from directory: URL, at archive: URL, preserveSymlinks: Bool = false) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    process.currentDirectoryURL = directory
    process.arguments = ["-q", "-r"] + (preserveSymlinks ? ["-y"] : []) + [archive.path, "."]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw NSError(domain: "ZIPFixture", code: Int(process.terminationStatus))
    }
}

private func candidate(for archive: URL) throws -> ArchiveCandidate {
    let values = try archive.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    return ArchiveCandidate(
        url: archive,
        size: UInt64(try XCTUnwrap(values.fileSize)),
        modificationDate: try XCTUnwrap(values.contentModificationDate),
        isGoogleDriveArchive: false,
        displayName: archive.lastPathComponent
    )
}

@discardableResult
private func extract(_ archive: URL, to destination: URL, removeUnderscores: Bool = false) throws -> ExtractionResult {
    let plan = try ArchivePlanner.plan(candidate: candidate(for: archive))
    return try ArchiveExtractor.extract(
        plan: plan,
        options: ExtractionOptions(destinationURL: destination, removeUnderscores: removeUnderscores)
    )
}
