import Foundation

public enum ArchiveScanner {
    public static func scan(
        sourceURL: URL,
        processAllZIPs: Bool = false
    ) throws -> [ArchiveCandidate] {
        let sourceURL = sourceURL.standardizedFileURL
        let fileManager = FileManager.default

        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw ArchiveScannerError.sourceDoesNotExist(sourceURL)
        }

        do {
            let values = try sourceURL.resourceValues(forKeys: [
                .isDirectoryKey,
                .isSymbolicLinkKey
            ])
            if values.isSymbolicLink == true {
                throw ArchiveScannerError.sourceIsSymbolicLink(sourceURL)
            }
            guard values.isDirectory == true else {
                throw ArchiveScannerError.sourceIsNotDirectory(sourceURL)
            }
        } catch let error as ArchiveScannerError {
            throw error
        } catch {
            throw ArchiveScannerError.cannotReadSource(sourceURL, error.localizedDescription)
        }

        let children: [URL]
        do {
            children = try fileManager.contentsOfDirectory(
                at: sourceURL,
                includingPropertiesForKeys: [
                    .isRegularFileKey,
                    .isSymbolicLinkKey,
                    .fileSizeKey,
                    .contentModificationDateKey,
                    .fileResourceIdentifierKey
                ],
                options: []
            )
        } catch {
            throw ArchiveScannerError.cannotReadSource(sourceURL, error.localizedDescription)
        }

        var candidates: [ArchiveCandidate] = []
        for url in children where url.pathExtension.caseInsensitiveCompare("zip") == .orderedSame {
            do {
                let values = try url.resourceValues(forKeys: [
                    .isRegularFileKey,
                    .isSymbolicLinkKey,
                    .fileSizeKey,
                    .contentModificationDateKey,
                    .fileResourceIdentifierKey
                ])
                guard values.isSymbolicLink != true,
                      values.isRegularFile == true,
                      let fileSize = values.fileSize,
                      let modificationDate = values.contentModificationDate,
                      fileSize >= 0 else {
                    continue
                }

                let isDriveArchive = isGoogleDriveArchiveName(url.lastPathComponent)
                guard processAllZIPs || isDriveArchive else { continue }

                candidates.append(
                    ArchiveCandidate(
                        url: url.standardizedFileURL,
                        size: UInt64(fileSize),
                        modificationDate: modificationDate,
                        isGoogleDriveArchive: isDriveArchive,
                        displayName: url.lastPathComponent,
                        fileIdentifier: values.fileResourceIdentifier.map { String(describing: $0) }
                    )
                )
            } catch {
                continue
            }
        }

        return candidates.sorted {
            let left = $0.url.lastPathComponent.precomposedStringWithCanonicalMapping
            let right = $1.url.lastPathComponent.precomposedStringWithCanonicalMapping
            let comparison = left.localizedStandardCompare(right)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return $0.url.path < $1.url.path
        }
    }

    static func isGoogleDriveArchiveName(_ name: String) -> Bool {
        name.range(
            of: #"^.+-[0-9]{8}T[0-9]{6}Z-[0-9]+-[0-9]{3}\.zip$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }
}

public struct ArchiveReadinessTracker: Sendable {
    public let minimumAge: TimeInterval
    public let requiredStableObservations: Int

    private struct Observation: Sendable {
        var size: UInt64
        var modificationDate: Date
        var unchangedObservationCount: Int
    }

    private var observations: [URL: Observation] = [:]

    public init(minimumAge: TimeInterval = 2, requiredStableObservations: Int = 2) {
        self.minimumAge = max(0, minimumAge)
        self.requiredStableObservations = max(2, requiredStableObservations)
    }

    public mutating func observe(
        _ candidate: ArchiveCandidate,
        at observationDate: Date = Date()
    ) -> Bool {
        let key = candidate.url.standardizedFileURL
        var observation = observations[key]

        if observation?.size == candidate.size,
           observation?.modificationDate == candidate.modificationDate {
            observation?.unchangedObservationCount += 1
        } else {
            observation = Observation(
                size: candidate.size,
                modificationDate: candidate.modificationDate,
                unchangedObservationCount: 1
            )
        }

        observations[key] = observation
        let oldEnough = observationDate.timeIntervalSince(candidate.modificationDate) >= minimumAge
        return oldEnough && (observation?.unchangedObservationCount ?? 0) >= requiredStableObservations
    }

    public mutating func forget(_ candidate: ArchiveCandidate) {
        observations.removeValue(forKey: candidate.url.standardizedFileURL)
    }

    public mutating func reset() {
        observations.removeAll(keepingCapacity: true)
    }

    public mutating func retainOnly(_ candidates: [ArchiveCandidate]) {
        let currentURLs = Set(candidates.map { $0.url.standardizedFileURL })
        observations = observations.filter { currentURLs.contains($0.key) }
    }
}
