import Foundation

public enum ArchiveExtractor {
    public static func extract(
        plan: ArchivePlan,
        options: ExtractionOptions
    ) throws -> ExtractionResult {
        let fileManager = FileManager.default
        let stagingRoot = fileManager.temporaryDirectory
            .appendingPathComponent("FolderFlow-\(UUID().uuidString)", isDirectory: true)
        let archiveSnapshot = stagingRoot.appendingPathComponent("archive.zip", isDirectory: false)
        let extractionRoot = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
        defer { try? fileManager.removeItem(at: stagingRoot) }

        do {
            try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: false)
        } catch {
            throw ArchiveExtractionError.extractionFailed(plan.candidate.url, error.localizedDescription)
        }

        try createVerifiedSnapshot(of: plan.candidate, at: archiveSnapshot)
        do {
            try fileManager.createDirectory(at: extractionRoot, withIntermediateDirectories: false)
        } catch {
            throw ArchiveExtractionError.extractionFailed(plan.candidate.url, error.localizedDescription)
        }
        try runDitto(archiveURL: archiveSnapshot, stagingURL: extractionRoot)
        let stagedTree = try inspectStagedTree(at: extractionRoot)

        var transaction = ExtractionTransaction(fileManager: fileManager)
        do {
            let destination = options.destinationURL.standardizedFileURL
            try transaction.prepareDestination(destination)
            try transaction.copyChildren(
                stagedTree.children,
                to: destination,
                removeUnderscores: options.removeUnderscores
            )
            return transaction.result(skippedSymlinkCount: stagedTree.skippedSymlinkCount)
        } catch {
            transaction.rollback()
            throw error
        }
    }

    private static func ensureArchiveIsUnchanged(_ candidate: ArchiveCandidate) throws {
        do {
            let values = try candidate.url.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .contentModificationDateKey,
                .fileResourceIdentifierKey
            ])
            let currentIdentifier = values.fileResourceIdentifier.map { String(describing: $0) }
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  values.fileSize.map(UInt64.init) == candidate.size,
                  values.contentModificationDate == candidate.modificationDate,
                  candidate.fileIdentifier == nil || currentIdentifier == candidate.fileIdentifier else {
                throw ArchiveExtractionError.archiveChanged(candidate.url)
            }
        } catch let error as ArchiveExtractionError {
            throw error
        } catch {
            throw ArchiveExtractionError.archiveChanged(candidate.url)
        }
    }

    private static func createVerifiedSnapshot(
        of candidate: ArchiveCandidate,
        at snapshotURL: URL
    ) throws {
        let fileManager = FileManager.default
        try ensureArchiveIsUnchanged(candidate)
        do {
            try fileManager.copyItem(at: candidate.url, to: snapshotURL)
        } catch {
            throw ArchiveExtractionError.extractionFailed(candidate.url, error.localizedDescription)
        }
        try ensureArchiveIsUnchanged(candidate)

        do {
            let values = try snapshotURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true,
                  values.fileSize.map(UInt64.init) == candidate.size else {
                throw ArchiveExtractionError.archiveChanged(candidate.url)
            }
        } catch let error as ArchiveExtractionError {
            throw error
        } catch {
            throw ArchiveExtractionError.extractionFailed(candidate.url, error.localizedDescription)
        }
    }

    private static func runDitto(archiveURL: URL, stagingURL: URL) throws {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archiveURL.path, stagingURL.path]
        process.standardOutput = output
        process.standardError = output

        do {
            try process.run()
        } catch {
            throw ArchiveExtractionError.extractionFailed(archiveURL, error.localizedDescription)
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let reason = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ArchiveExtractionError.extractionFailed(
                archiveURL,
                reason?.isEmpty == false ? reason! : "ditto exited with status \(process.terminationStatus)"
            )
        }
    }

    private static func inspectStagedTree(at root: URL) throws -> StagedTree {
        let fileManager = FileManager.default
        let children = try stagedChildren(in: root, relativeTo: root, fileManager: fileManager)
        return StagedTree(
            children: children.nodes,
            skippedSymlinkCount: children.skippedSymlinkCount
        )
    }

    private static func stagedChildren(
        in directory: URL,
        relativeTo root: URL,
        fileManager: FileManager
    ) throws -> (nodes: [StagedNode], skippedSymlinkCount: Int) {
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ).sorted { $0.lastPathComponent < $1.lastPathComponent }

        var nodes: [StagedNode] = []
        var skippedSymlinkCount = 0
        for url in urls {
            let relativePath = relativePath(of: url, from: root)
            do {
                try ArchiveEntryPathValidator.validate(relativePath)
            } catch let ArchivePlanningError.unsafeEntry(_, reason) {
                throw ArchiveExtractionError.unsafeExtractedEntry(path: relativePath, reason: reason)
            }

            let values = try url.resourceValues(forKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ])
            if values.isSymbolicLink == true {
                skippedSymlinkCount += 1
                continue
            }
            if values.isDirectory == true {
                let children = try stagedChildren(in: url, relativeTo: root, fileManager: fileManager)
                skippedSymlinkCount += children.skippedSymlinkCount
                nodes.append(.directory(url: url, children: children.nodes))
            } else if values.isRegularFile == true {
                nodes.append(.file(url: url))
            } else {
                throw ArchiveExtractionError.unsupportedExtractedEntry(url)
            }
        }
        return (nodes, skippedSymlinkCount)
    }

    private static func relativePath(of url: URL, from root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return String(path.dropFirst(rootPath.count + 1))
    }
}

private struct StagedTree {
    let children: [StagedNode]
    let skippedSymlinkCount: Int
}

private indirect enum StagedNode {
    case directory(url: URL, children: [StagedNode])
    case file(url: URL)

    var url: URL {
        switch self {
        case .directory(let url, _), .file(let url): url
        }
    }
}

private struct ExtractionTransaction {
    private struct CreatedFile {
        let url: URL
        let identity: FileIdentity
    }

    private struct FileIdentity: Equatable {
        let system: UInt64
        let file: UInt64
    }

    let fileManager: FileManager
    private(set) var createdURLs: [URL] = []
    private var createdFiles: [CreatedFile] = []
    private(set) var createdDirectories: [URL] = []
    private(set) var fileCount = 0
    private(set) var directoryCount = 0
    private(set) var collisionCount = 0

    init(fileManager: FileManager) {
        self.fileManager = fileManager
    }

    mutating func prepareDestination(_ destination: URL) throws {
        switch try nodeType(at: destination) {
        case nil:
            do {
                try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                createdDirectories.append(destination)
                createdURLs.append(destination)
            } catch {
                throw ArchiveExtractionError.cannotCreateDestination(destination, error.localizedDescription)
            }
        case .typeDirectory:
            break
        case .typeSymbolicLink:
            throw ArchiveExtractionError.destinationIsSymbolicLink(destination)
        default:
            throw ArchiveExtractionError.destinationIsNotDirectory(destination)
        }
    }

    mutating func copyChildren(
        _ children: [StagedNode],
        to destination: URL,
        removeUnderscores: Bool
    ) throws {
        for child in children {
            let name = try transformedName(
                child.url.lastPathComponent,
                removeUnderscores: removeUnderscores
            )
            switch child {
            case .directory(_, let grandchildren):
                directoryCount += 1
                let childDestination = try prepareChildDirectory(named: name, in: destination)
                try copyChildren(
                    grandchildren,
                    to: childDestination,
                    removeUnderscores: removeUnderscores
                )
            case .file(let source):
                let target = try availableFileURL(named: name, in: destination)
                try copyFile(source, to: target)
                fileCount += 1
            }
        }
    }

    func result(skippedSymlinkCount: Int) -> ExtractionResult {
        ExtractionResult(
            fileCount: fileCount,
            directoryCount: directoryCount,
            collisionCount: collisionCount,
            skippedSymlinkCount: skippedSymlinkCount,
            createdURLs: createdURLs
        )
    }

    mutating func rollback() {
        for createdFile in createdFiles.reversed() {
            if (try? fileIdentity(at: createdFile.url)) == createdFile.identity {
                try? fileManager.removeItem(at: createdFile.url)
            }
        }
        for url in createdDirectories.reversed() {
            if let children = try? fileManager.contentsOfDirectory(atPath: url.path), children.isEmpty {
                try? fileManager.removeItem(at: url)
            }
        }
        createdFiles.removeAll()
        createdDirectories.removeAll()
        createdURLs.removeAll()
    }

    private mutating func prepareChildDirectory(named name: String, in parent: URL) throws -> URL {
        var suffix = 1
        while true {
            let candidateName = suffix == 1 ? name : suffixedName(name, suffix: suffix)
            let candidate = parent.appendingPathComponent(candidateName, isDirectory: true)
            switch try nodeType(at: candidate) {
            case nil:
                do {
                    try fileManager.createDirectory(at: candidate, withIntermediateDirectories: false)
                    createdDirectories.append(candidate)
                    createdURLs.append(candidate)
                    if suffix > 1 { collisionCount += 1 }
                    return candidate
                } catch {
                    throw ArchiveExtractionError.cannotCreateDestination(candidate, error.localizedDescription)
                }
            case .typeDirectory:
                return candidate
            case .typeSymbolicLink:
                throw ArchiveExtractionError.destinationContainsSymbolicLink(candidate)
            default:
                suffix += 1
            }
        }
    }

    private mutating func availableFileURL(named name: String, in parent: URL) throws -> URL {
        var suffix = 1
        while true {
            let candidateName = suffix == 1 ? name : suffixedName(name, suffix: suffix)
            let candidate = parent.appendingPathComponent(candidateName, isDirectory: false)
            if try nodeType(at: candidate) == nil {
                if suffix > 1 { collisionCount += 1 }
                return candidate
            }
            suffix += 1
        }
    }

    private mutating func copyFile(_ source: URL, to destination: URL) throws {
        let temporaryURL = destination.deletingLastPathComponent()
            .appendingPathComponent(".FolderFlow-\(UUID().uuidString).tmp")
        do {
            try fileManager.copyItem(at: source, to: temporaryURL)
            try fileManager.moveItem(at: temporaryURL, to: destination)
            createdFiles.append(CreatedFile(url: destination, identity: try fileIdentity(at: destination)))
            createdURLs.append(destination)
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw ArchiveExtractionError.cannotWriteFile(destination, error.localizedDescription)
        }
    }

    private func transformedName(_ name: String, removeUnderscores: Bool) throws -> String {
        let transformed = removeUnderscores ? name.replacingOccurrences(of: "_", with: "") : name
        guard !transformed.isEmpty, transformed != ".", transformed != ".." else {
            throw ArchiveExtractionError.unsafeExtractedEntry(
                path: name,
                reason: "removing underscores would create an invalid path component"
            )
        }
        return transformed
    }

    private func suffixedName(_ name: String, suffix: Int) -> String {
        let nsName = name as NSString
        let pathExtension = nsName.pathExtension
        guard !pathExtension.isEmpty else { return "\(name) \(suffix)" }
        let stem = nsName.deletingPathExtension
        return "\(stem) \(suffix).\(pathExtension)"
    }

    private func nodeType(at url: URL) throws -> FileAttributeType? {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            return attributes[.type] as? FileAttributeType
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) {
            return nil
        }
    }

    private func fileIdentity(at url: URL) throws -> FileIdentity {
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        guard let system = attributes[.systemNumber] as? NSNumber,
              let file = attributes[.systemFileNumber] as? NSNumber else {
            throw ArchiveExtractionError.cannotWriteFile(url, "filesystem identity is unavailable")
        }
        return FileIdentity(system: system.uint64Value, file: file.uint64Value)
    }
}
