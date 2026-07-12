import Foundation

public struct ArchiveCandidate: Equatable, Hashable, Sendable {
    public let url: URL
    public let size: UInt64
    public let modificationDate: Date
    public let isGoogleDriveArchive: Bool
    public let displayName: String
    public let fileIdentifier: String?

    public init(
        url: URL,
        size: UInt64,
        modificationDate: Date,
        isGoogleDriveArchive: Bool,
        displayName: String,
        fileIdentifier: String? = nil
    ) {
        self.url = url
        self.size = size
        self.modificationDate = modificationDate
        self.isGoogleDriveArchive = isGoogleDriveArchive
        self.displayName = displayName
        self.fileIdentifier = fileIdentifier
    }
}

public struct ArchivePlan: Equatable, Sendable {
    public let candidate: ArchiveCandidate
    public let entryPaths: [String]

    public var entryCount: Int { entryPaths.count }

    init(candidate: ArchiveCandidate, entryPaths: [String]) {
        self.candidate = candidate
        self.entryPaths = entryPaths
    }
}

public struct ExtractionOptions: Equatable, Sendable {
    public let destinationURL: URL
    public let removeUnderscores: Bool

    public init(destinationURL: URL, removeUnderscores: Bool = false) {
        self.destinationURL = destinationURL
        self.removeUnderscores = removeUnderscores
    }
}

public struct ExtractionResult: Equatable, Sendable {
    public let fileCount: Int
    public let directoryCount: Int
    public let collisionCount: Int
    public let skippedSymlinkCount: Int
    public let createdURLs: [URL]

    public init(
        fileCount: Int,
        directoryCount: Int,
        collisionCount: Int,
        skippedSymlinkCount: Int,
        createdURLs: [URL]
    ) {
        self.fileCount = fileCount
        self.directoryCount = directoryCount
        self.collisionCount = collisionCount
        self.skippedSymlinkCount = skippedSymlinkCount
        self.createdURLs = createdURLs
    }
}

public enum ArchiveScannerError: Error, Equatable, LocalizedError, Sendable {
    case sourceDoesNotExist(URL)
    case sourceIsNotDirectory(URL)
    case sourceIsSymbolicLink(URL)
    case cannotReadSource(URL, String)

    public var errorDescription: String? {
        switch self {
        case .sourceDoesNotExist(let url):
            "The source folder does not exist: \(url.path)"
        case .sourceIsNotDirectory(let url):
            "The selected source is not a folder: \(url.path)"
        case .sourceIsSymbolicLink(let url):
            "The source folder cannot be a symbolic link: \(url.path)"
        case .cannotReadSource(let url, let reason):
            "The source folder could not be read (\(url.path)): \(reason)"
        }
    }
}

public enum ArchivePlanningError: Error, Equatable, LocalizedError, Sendable {
    case archiveDoesNotExist(URL)
    case archiveIsNotRegularFile(URL)
    case archiveIsSymbolicLink(URL)
    case unsupportedArchiveExtension(URL)
    case inspectionFailed(URL, String)
    case invalidListingEncoding(URL)
    case unsafeEntry(path: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .archiveDoesNotExist(let url):
            "The ZIP archive does not exist: \(url.path)"
        case .archiveIsNotRegularFile(let url):
            "The archive is not a regular file: \(url.path)"
        case .archiveIsSymbolicLink(let url):
            "The archive cannot be a symbolic link: \(url.path)"
        case .unsupportedArchiveExtension(let url):
            "The selected archive is not a .zip file: \(url.lastPathComponent)"
        case .inspectionFailed(let url, let reason):
            "The ZIP archive could not be inspected (\(url.lastPathComponent)): \(reason)"
        case .invalidListingEncoding(let url):
            "The ZIP archive contains entry names that are not valid UTF-8: \(url.lastPathComponent)"
        case .unsafeEntry(let path, let reason):
            "The ZIP archive contains an unsafe entry '\(path)': \(reason)"
        }
    }
}

public enum ArchiveExtractionError: Error, Equatable, LocalizedError, Sendable {
    case archiveChanged(URL)
    case destinationIsNotDirectory(URL)
    case destinationIsSymbolicLink(URL)
    case destinationContainsSymbolicLink(URL)
    case extractionFailed(URL, String)
    case unsafeExtractedEntry(path: String, reason: String)
    case unsupportedExtractedEntry(URL)
    case cannotCreateDestination(URL, String)
    case cannotWriteFile(URL, String)

    public var errorDescription: String? {
        switch self {
        case .archiveChanged(let url):
            "The ZIP archive changed after it was planned: \(url.lastPathComponent)"
        case .destinationIsNotDirectory(let url):
            "The extraction destination is not a folder: \(url.path)"
        case .destinationIsSymbolicLink(let url):
            "The extraction destination cannot be a symbolic link: \(url.path)"
        case .destinationContainsSymbolicLink(let url):
            "Extraction cannot continue through a symbolic link in the destination: \(url.path)"
        case .extractionFailed(let url, let reason):
            "The ZIP archive could not be extracted (\(url.lastPathComponent)): \(reason)"
        case .unsafeExtractedEntry(let path, let reason):
            "The extracted archive contains an unsafe entry '\(path)': \(reason)"
        case .unsupportedExtractedEntry(let url):
            "The archive contains an unsupported file type: \(url.lastPathComponent)"
        case .cannotCreateDestination(let url, let reason):
            "The destination folder could not be created (\(url.path)): \(reason)"
        case .cannotWriteFile(let url, let reason):
            "The extracted file could not be written (\(url.path)): \(reason)"
        }
    }
}
