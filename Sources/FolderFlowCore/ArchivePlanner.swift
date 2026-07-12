import Foundation

public enum ArchivePlanner {
    public static func plan(candidate: ArchiveCandidate) throws -> ArchivePlan {
        try validateCandidate(candidate)
        let output = try runZipInfo(for: candidate.url)

        guard let listing = String(data: output, encoding: .utf8) else {
            throw ArchivePlanningError.invalidListingEncoding(candidate.url)
        }

        var entryPaths = listing.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if entryPaths.last == "" {
            entryPaths.removeLast()
        }
        entryPaths = try ArchiveEntryPathValidator.validate(entryPaths)
        return ArchivePlan(candidate: candidate, entryPaths: entryPaths)
    }

    private static func validateCandidate(_ candidate: ArchiveCandidate) throws {
        let url = candidate.url.standardizedFileURL
        guard url.pathExtension.caseInsensitiveCompare("zip") == .orderedSame else {
            throw ArchivePlanningError.unsupportedArchiveExtension(url)
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ArchivePlanningError.archiveDoesNotExist(url)
        }

        do {
            let values = try url.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey
            ])
            if values.isSymbolicLink == true {
                throw ArchivePlanningError.archiveIsSymbolicLink(url)
            }
            guard values.isRegularFile == true else {
                throw ArchivePlanningError.archiveIsNotRegularFile(url)
            }
        } catch let error as ArchivePlanningError {
            throw error
        } catch {
            throw ArchivePlanningError.inspectionFailed(url, error.localizedDescription)
        }
    }

    private static func runZipInfo(for archiveURL: URL) throws -> Data {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        process.arguments = ["-1", archiveURL.path]
        process.standardOutput = output
        process.standardError = output

        do {
            try process.run()
        } catch {
            throw ArchivePlanningError.inspectionFailed(archiveURL, error.localizedDescription)
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let reason = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ArchivePlanningError.inspectionFailed(
                archiveURL,
                reason?.isEmpty == false ? reason! : "zipinfo exited with status \(process.terminationStatus)"
            )
        }
        return data
    }
}

enum ArchiveEntryPathValidator {
    static func validate(_ paths: [String]) throws -> [String] {
        try paths.map { path in
            try validate(path)
            return path
        }
    }

    static func validate(_ path: String) throws {
        guard !path.isEmpty else {
            throw ArchivePlanningError.unsafeEntry(path: path, reason: "entry names cannot be empty")
        }
        guard !path.hasPrefix("/") else {
            throw ArchivePlanningError.unsafeEntry(path: path, reason: "absolute paths are not allowed")
        }
        guard !path.contains("\\") else {
            throw ArchivePlanningError.unsafeEntry(path: path, reason: "backslashes are not allowed in entry paths")
        }
        guard !path.unicodeScalars.contains(where: {
            $0.value == 0 || CharacterSet.controlCharacters.contains($0)
        }) else {
            throw ArchivePlanningError.unsafeEntry(path: path, reason: "control characters are not allowed")
        }

        let isDirectoryEntry = path.hasSuffix("/")
        let pathWithoutTrailingSlash = isDirectoryEntry ? String(path.dropLast()) : path
        guard !pathWithoutTrailingSlash.isEmpty else {
            throw ArchivePlanningError.unsafeEntry(path: path, reason: "the archive root is not a valid entry")
        }
        guard !pathWithoutTrailingSlash.hasSuffix("/") else {
            throw ArchivePlanningError.unsafeEntry(path: path, reason: "empty path components are not allowed")
        }

        let components = pathWithoutTrailingSlash.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.contains(where: { $0.isEmpty }) else {
            throw ArchivePlanningError.unsafeEntry(path: path, reason: "empty path components are not allowed")
        }
        guard !components.contains(where: { $0 == "." || $0 == ".." }) else {
            throw ArchivePlanningError.unsafeEntry(path: path, reason: "'.' and '..' path components are not allowed")
        }
        if let first = components.first,
           first.range(of: #"^[A-Za-z]:$"#, options: .regularExpression) != nil {
            throw ArchivePlanningError.unsafeEntry(path: path, reason: "drive-qualified paths are not allowed")
        }
    }
}
