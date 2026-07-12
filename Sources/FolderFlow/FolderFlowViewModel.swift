import AppKit
import FolderFlowCore
import Foundation

@MainActor
final class FolderFlowViewModel: ObservableObject {
    enum ArchiveScope: String, CaseIterable, Identifiable {
        case googleDrive
        case allZIPs

        var id: Self { self }

        var title: String {
            switch self {
            case .googleDrive: return "Google Drive only"
            case .allZIPs: return "All ZIPs"
            }
        }

        var processAllZIPs: Bool { self == .allZIPs }
    }

    enum Operation: Equatable {
        case idle
        case scanning
        case extracting(String)

        var showsProgress: Bool { self != .idle }

        var title: String {
            switch self {
            case .idle: return "Idle"
            case .scanning: return "Scanning ZIP inbox"
            case let .extracting(name): return "Extracting \(name)"
            }
        }

        var isExtracting: Bool {
            if case .extracting = self { return true }
            return false
        }
    }

    enum QueueReadiness: Equatable {
        case unknown
        case stabilizing
        case ready

        var title: String {
            switch self {
            case .unknown: return "Checking"
            case .stabilizing: return "Stabilizing"
            case .ready: return "Ready"
            }
        }

        var icon: String {
            switch self {
            case .unknown: return "questionmark.circle"
            case .stabilizing: return "clock"
            case .ready: return "checkmark.circle.fill"
            }
        }
    }

    enum QueueStatus: Equatable {
        case waiting
        case ready
        case extracting
        case completed
        case failed

        var title: String {
            switch self {
            case .waiting: return "Waiting"
            case .ready: return "Queued"
            case .extracting: return "Extracting"
            case .completed: return "Complete"
            case .failed: return "Failed"
            }
        }

        var icon: String {
            switch self {
            case .waiting: return "ellipsis.circle"
            case .ready: return "tray.full"
            case .extracting: return "arrow.down.doc"
            case .completed: return "checkmark.circle.fill"
            case .failed: return "exclamationmark.octagon.fill"
            }
        }
    }

    struct QueueEntry: Identifiable, Equatable {
        let id: String
        let name: String
        let url: URL
        let byteCount: Int64
        var readiness: QueueReadiness
        var status: QueueStatus

        var formattedSize: String {
            ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
        }

        var accessibilityDescription: String {
            "\(name), \(formattedSize), \(readiness.title), \(status.title)"
        }
    }

    struct HistoryEntry: Identifiable, Equatable {
        let id = UUID()
        let archiveName: String
        let date: Date
        let fileCount: Int
        let collisionCount: Int
        let errorMessage: String?

        var succeeded: Bool { errorMessage == nil }

        var formattedDate: String {
            date.formatted(date: .omitted, time: .shortened)
        }

        var accessibilityDescription: String {
            if let errorMessage {
                return "\(archiveName), failed: \(errorMessage)"
            }
            return "\(archiveName), extracted \(fileCount) files, \(collisionCount) collisions"
        }
    }

    @Published var sourceURL: URL? { didSet { configurationDidChange() } }
    @Published var destinationURL: URL? { didSet { configurationDidChange() } }
    @Published var archiveScope: ArchiveScope = .googleDrive { didSet { configurationDidChange() } }
    @Published var removeUnderscores = true { didSet { configurationDidChange() } }

    @Published private(set) var isMonitoring = false
    @Published private(set) var operation: Operation = .idle
    @Published private(set) var queue: [QueueEntry] = []
    @Published private(set) var history: [HistoryEntry] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var lastScanDate: Date?

    private var configurationGeneration: UInt64 = 0
    private var monitorTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var extractionTask: Task<Void, Never>?
    private var readinessTracker = ArchiveReadinessTracker()
    private var candidatesByFingerprint: [String: ArchiveCandidate] = [:]
    private var processedFingerprints: Set<String>
    private let fingerprintStore = ProcessedFingerprintStore()
    private let defaults = UserDefaults.standard

    init() {
        let savedSourcePath = defaults.string(forKey: SettingsKey.sourcePath)
        let savedDestinationPath = defaults.string(forKey: SettingsKey.destinationPath)
        let savedScope = defaults.string(forKey: SettingsKey.archiveScope)
            .flatMap(ArchiveScope.init(rawValue:))
        let hasSavedUnderscoreSetting = defaults.object(forKey: SettingsKey.removeUnderscores) != nil
        let savedRemoveUnderscores = defaults.bool(forKey: SettingsKey.removeUnderscores)
        let shouldResumeMonitoring = defaults.bool(forKey: SettingsKey.monitoringEnabled)

        processedFingerprints = fingerprintStore.load()
        if let path = savedSourcePath {
            sourceURL = URL(fileURLWithPath: path, isDirectory: true)
        }
        if let path = savedDestinationPath {
            destinationURL = URL(fileURLWithPath: path, isDirectory: true)
        }
        if let savedScope {
            archiveScope = savedScope
        }
        if hasSavedUnderscoreSetting {
            removeUnderscores = savedRemoveUnderscores
        }

        if shouldResumeMonitoring {
            Task { @MainActor [weak self] in
                self?.setMonitoring(true)
            }
        }
    }

    deinit {
        monitorTask?.cancel()
        scanTask?.cancel()
        extractionTask?.cancel()
    }

    var controlsAreLocked: Bool { operation.isExtracting }

    var canScan: Bool {
        sourceURL != nil && !operation.showsProgress
    }

    var canExtractReady: Bool {
        destinationURL != nil
            && queue.contains {
                $0.readiness == .ready && ($0.status == .ready || $0.status == .failed)
            }
            && !operation.showsProgress
    }

    var canToggleMonitoring: Bool {
        if isMonitoring { return !operation.isExtracting }
        return sourceURL != nil && destinationURL != nil && !operation.showsProgress
    }

    var statusText: String {
        switch operation {
        case .scanning: return "Scanning"
        case let .extracting(name): return "Extracting \(name)"
        case .idle where isMonitoring: return "Monitoring"
        case .idle: return "Paused"
        }
    }

    var queueSummary: String {
        guard !queue.isEmpty else {
            if let lastScanDate {
                return "Last scan \(lastScanDate.formatted(date: .omitted, time: .shortened))"
            }
            return "Waiting for first scan"
        }

        let readyCount = queue.lazy.filter { $0.readiness == .ready && $0.status == .ready }.count
        let count = queue.count
        return "\(count) \(count == 1 ? "archive" : "archives") - \(readyCount) ready"
    }

    func chooseSource() {
        chooseFolder(title: "Choose ZIP Inbox", prompt: "Choose") { [weak self] url in
            self?.sourceURL = url
        }
    }

    func chooseDestination() {
        chooseFolder(title: "Choose Extraction Destination", prompt: "Choose") { [weak self] url in
            self?.destinationURL = url
        }
    }

    func revealDestination() {
        guard let destinationURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([destinationURL])
    }

    func setMonitoring(_ enabled: Bool) {
        guard enabled != isMonitoring else { return }
        if enabled {
            guard sourceURL != nil, destinationURL != nil else {
                errorMessage = "Choose both a ZIP inbox and extraction destination before monitoring."
                return
            }
            isMonitoring = true
            defaults.set(true, forKey: SettingsKey.monitoringEnabled)
            startMonitorLoop()
        } else {
            stopMonitoring()
        }
    }

    func stopMonitoring() {
        isMonitoring = false
        defaults.set(false, forKey: SettingsKey.monitoringEnabled)
        monitorTask?.cancel()
        monitorTask = nil
    }

    func scanNow() {
        guard canScan else { return }
        scheduleScan(extractWhenReady: false)
    }

    func extractReady() {
        guard canExtractReady else { return }
        scheduleExtraction(includeFailures: true)
    }

    func dismissError() {
        errorMessage = nil
    }

    private func startMonitorLoop() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isMonitoring else { return }
                if self.operation == .idle {
                    self.scheduleScan(extractWhenReady: true)
                }

                do {
                    try await Task.sleep(for: .seconds(3))
                } catch {
                    return
                }
            }
        }
    }

    private func scheduleScan(extractWhenReady: Bool) {
        guard let sourceURL, operation == .idle else { return }
        let generation = configurationGeneration
        let processAllZIPs = archiveScope.processAllZIPs

        scanTask?.cancel()
        scanTask = Task { [weak self] in
            guard let self else { return }
            self.operation = .scanning
            self.errorMessage = nil

            do {
                let candidates = try await self.scanArchives(
                    sourceURL: sourceURL,
                    processAllZIPs: processAllZIPs
                )
                try Task.checkCancellation()
                guard generation == self.configurationGeneration else { return }

                self.queue = self.makeQueue(from: candidates)
                self.lastScanDate = Date()
                self.operation = .idle

                if extractWhenReady && self.isMonitoring && self.queue.contains(where: {
                    $0.readiness == .ready && $0.status == .ready
                }) {
                    self.scheduleExtraction(includeFailures: false)
                }
            } catch is CancellationError {
                if generation == self.configurationGeneration {
                    self.operation = .idle
                }
            } catch {
                guard generation == self.configurationGeneration else { return }
                self.operation = .idle
                self.errorMessage = Self.humanReadableMessage(for: error, action: "scan the ZIP inbox")
            }
        }
    }

    private func scheduleExtraction(includeFailures: Bool) {
        guard let destinationURL, operation == .idle else { return }
        let generation = configurationGeneration
        let removeUnderscores = removeUnderscores
        let readyIDs = queue.compactMap {
            let hasEligibleStatus = $0.status == .ready || (includeFailures && $0.status == .failed)
            return $0.readiness == .ready && hasEligibleStatus ? $0.id : nil
        }
        guard !readyIDs.isEmpty else { return }

        extractionTask?.cancel()
        extractionTask = Task { [weak self] in
            guard let self else { return }
            for id in readyIDs {
                guard !Task.isCancelled, generation == self.configurationGeneration else { return }
                guard let index = self.queue.firstIndex(where: { $0.id == id }) else { continue }

                let archive = self.queue[index]
                self.queue[index].status = .extracting
                self.operation = .extracting(archive.name)
                self.errorMessage = nil

                do {
                    let summary = try await self.extractArchive(
                        id: id,
                        destinationURL: destinationURL,
                        removeUnderscores: removeUnderscores
                    )
                    try Task.checkCancellation()
                    guard generation == self.configurationGeneration else { return }

                    if let currentIndex = self.queue.firstIndex(where: { $0.id == id }) {
                        self.queue[currentIndex].status = .completed
                    }
                    self.processedFingerprints.insert(id)
                    do {
                        try self.fingerprintStore.save(self.processedFingerprints)
                    } catch {
                        self.errorMessage = "The archive was extracted, but FolderFlow could not save its processed fingerprint: \(error.localizedDescription)"
                    }
                    self.prependHistory(HistoryEntry(
                        archiveName: archive.name,
                        date: Date(),
                        fileCount: summary.fileCount,
                        collisionCount: summary.collisionCount,
                        errorMessage: nil
                    ))
                } catch is CancellationError {
                    return
                } catch {
                    guard generation == self.configurationGeneration else { return }
                    if let currentIndex = self.queue.firstIndex(where: { $0.id == id }) {
                        self.queue[currentIndex].status = .failed
                    }
                    let message = Self.humanReadableMessage(for: error, action: "extract \(archive.name)")
                    self.prependHistory(HistoryEntry(
                        archiveName: archive.name,
                        date: Date(),
                        fileCount: 0,
                        collisionCount: 0,
                        errorMessage: message
                    ))
                    self.errorMessage = message
                }
            }

            if generation == self.configurationGeneration {
                self.operation = .idle
            }
        }
    }

    private func configurationDidChange() {
        defaults.set(sourceURL?.path, forKey: SettingsKey.sourcePath)
        defaults.set(destinationURL?.path, forKey: SettingsKey.destinationPath)
        defaults.set(archiveScope.rawValue, forKey: SettingsKey.archiveScope)
        defaults.set(removeUnderscores, forKey: SettingsKey.removeUnderscores)
        configurationGeneration &+= 1
        scanTask?.cancel()
        scanTask = nil
        readinessTracker.reset()
        candidatesByFingerprint.removeAll(keepingCapacity: true)
        queue = []
        lastScanDate = nil
        errorMessage = nil
        if !operation.isExtracting {
            operation = .idle
        }
    }

    private func prependHistory(_ entry: HistoryEntry) {
        history.insert(entry, at: 0)
        if history.count > 50 {
            history.removeLast(history.count - 50)
        }
    }

    private func chooseFolder(title: String, prompt: String, completion: @escaping (URL) -> Void) {
        guard !controlsAreLocked else { return }
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            completion(url.standardizedFileURL)
        }
    }

    private static func humanReadableMessage(for error: Error, action: String) -> String {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError:
                return "FolderFlow does not have permission to \(action). Choose a folder you can access."
            case NSFileNoSuchFileError:
                return "A file disappeared while FolderFlow tried to \(action). Scan again to refresh the queue."
            default:
                break
            }
        }

        let description = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? "FolderFlow could not \(action)." : description
    }
}

private enum SettingsKey {
    static let sourcePath = "sourcePath"
    static let destinationPath = "destinationPath"
    static let archiveScope = "archiveScope"
    static let removeUnderscores = "removeUnderscores"
    static let monitoringEnabled = "monitoringEnabled"
}

private struct ExtractionSummary: Sendable {
    let fileCount: Int
    let collisionCount: Int
}

private extension FolderFlowViewModel {
    func scanArchives(sourceURL: URL, processAllZIPs: Bool) async throws -> [ArchiveCandidate] {
        try await Task.detached(priority: .utility) {
            try ArchiveScanner.scan(sourceURL: sourceURL, processAllZIPs: processAllZIPs)
        }.value
    }

    func makeQueue(from candidates: [ArchiveCandidate]) -> [QueueEntry] {
        var updatedCandidates: [String: ArchiveCandidate] = [:]
        readinessTracker.retainOnly(candidates)

        let entries = candidates.compactMap { candidate -> QueueEntry? in
            let fingerprint = Self.fingerprint(for: candidate)
            guard !processedFingerprints.contains(fingerprint) else {
                readinessTracker.forget(candidate)
                return nil
            }

            let previous = queue.first { $0.id == fingerprint }
            let isReady = readinessTracker.observe(candidate)
            let readiness: QueueReadiness = isReady
                ? .ready
                : (previous == nil ? .unknown : .stabilizing)
            let status: QueueStatus
            if isReady {
                status = previous?.status == .failed ? .failed : .ready
            } else {
                status = .waiting
            }

            updatedCandidates[fingerprint] = candidate
            return QueueEntry(
                id: fingerprint,
                name: candidate.displayName,
                url: candidate.url,
                byteCount: Int64(clamping: candidate.size),
                readiness: readiness,
                status: status
            )
        }

        candidatesByFingerprint = updatedCandidates
        return entries
    }

    func extractArchive(
        id: String,
        destinationURL: URL,
        removeUnderscores: Bool
    ) async throws -> ExtractionSummary {
        guard let candidate = candidatesByFingerprint[id] else {
            throw MissingCandidateError()
        }

        let result = try await Task.detached(priority: .userInitiated) {
            let plan = try ArchivePlanner.plan(candidate: candidate)
            let options = ExtractionOptions(
                destinationURL: destinationURL,
                removeUnderscores: removeUnderscores
            )
            return try ArchiveExtractor.extract(plan: plan, options: options)
        }.value

        readinessTracker.forget(candidate)
        return ExtractionSummary(
            fileCount: result.fileCount,
            collisionCount: result.collisionCount
        )
    }

    static func fingerprint(for candidate: ArchiveCandidate) -> String {
        let modification = candidate.modificationDate.timeIntervalSinceReferenceDate.bitPattern
        return "\(candidate.url.standardizedFileURL.path)|\(candidate.size)|\(modification)"
    }
}

private struct MissingCandidateError: LocalizedError {
    var errorDescription: String? {
        "The archive is no longer in the current scan. Scan again and retry."
    }
}

private struct ProcessedFingerprintStore {
    private let fileManager = FileManager.default

    private var fileURL: URL {
        let baseURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return baseURL
            .appendingPathComponent("FolderFlow", isDirectory: true)
            .appendingPathComponent("processed-archives.json", isDirectory: false)
    }

    func load() -> Set<String> {
        guard let data = try? Data(contentsOf: fileURL),
              let fingerprints = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(fingerprints)
    }

    func save(_ fingerprints: Set<String>) throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(fingerprints.sorted())
        try data.write(to: fileURL, options: .atomic)
    }
}
