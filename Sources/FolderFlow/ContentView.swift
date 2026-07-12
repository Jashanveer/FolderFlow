import SwiftUI

struct ContentView: View {
    @StateObject private var model = FolderFlowViewModel()

    private let teal = Color(red: 0.12, green: 0.62, blue: 0.58)
    private let amber = Color(red: 0.93, green: 0.61, blue: 0.20)

    var body: some View {
        ZStack {
            VisualEffectView()
                .ignoresSafeArea()

            Color.black.opacity(0.16)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                appHeader
                Divider().overlay(Color.white.opacity(0.1))

                VStack(spacing: 14) {
                    configurationPanel

                    HStack(spacing: 14) {
                        queuePanel
                            .frame(minWidth: 470)
                        historyPanel
                            .frame(minWidth: 280, idealWidth: 320, maxWidth: 360)
                    }
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
        .alert("FolderFlow", isPresented: errorBinding) {
            Button("OK") { model.dismissError() }
        } message: {
            Text(model.errorMessage ?? "An unexpected error occurred.")
        }
    }

    private var appHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "archivebox.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(teal)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("FolderFlow")
                    .font(.system(size: 17, weight: .semibold))
                Text("Google Drive archive monitor")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            statusIndicator

            Button {
                model.revealDestination()
            } label: {
                Image(systemName: "arrow.forward.square")
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.bordered)
            .disabled(model.destinationURL == nil)
            .help("Reveal the extraction destination in Finder")
            .accessibilityLabel("Reveal extraction destination")
        }
        .padding(.horizontal, 20)
        .padding(.top, 13)
        .padding(.bottom, 11)
    }

    private var statusIndicator: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .shadow(color: statusColor.opacity(0.55), radius: model.isMonitoring ? 4 : 0)
                .accessibilityHidden(true)
            Text(model.statusText)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.14), in: Capsule())
        .overlay { Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(model.statusText)")
    }

    private var configurationPanel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                folderPicker(
                    title: "ZIP Inbox",
                    url: model.sourceURL,
                    icon: "tray.and.arrow.down.fill",
                    action: model.chooseSource
                )

                Image(systemName: "arrow.right")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)

                folderPicker(
                    title: "Extraction Destination",
                    url: model.destinationURL,
                    icon: "folder.fill.badge.plus",
                    action: model.chooseDestination
                )
            }

            Divider().overlay(Color.white.opacity(0.08))

            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ARCHIVES")
                        .sectionLabel()
                    Picker("Archives", selection: $model.archiveScope) {
                        ForEach(FolderFlowViewModel.ArchiveScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 270)
                    .disabled(model.controlsAreLocked)
                    .help("Choose whether to scan only Google Drive downloads or every ZIP archive")
                }

                Toggle("Remove underscores", isOn: $model.removeUnderscores)
                    .toggleStyle(.switch)
                    .disabled(model.controlsAreLocked)
                    .help("Replace underscores in extracted file and folder names")

                Spacer()

                Button {
                    model.scanNow()
                } label: {
                    Label("Scan Now", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canScan)
                .keyboardShortcut("r", modifiers: [.command])
                .help("Scan the ZIP inbox now")

                Button {
                    model.extractReady()
                } label: {
                    Label("Extract Ready", systemImage: "archivebox.badge.clock")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canExtractReady)
                .help("Extract every ready archive in queue order")

                Toggle(isOn: monitoringBinding) {
                    Label(model.isMonitoring ? "Monitoring On" : "Start Monitoring",
                          systemImage: model.isMonitoring ? "pause.circle.fill" : "play.circle.fill")
                        .fontWeight(.semibold)
                }
                .toggleStyle(.button)
                .buttonStyle(.borderedProminent)
                .tint(model.isMonitoring ? amber : teal)
                .controlSize(.large)
                .disabled(!model.canToggleMonitoring)
                .help(model.isMonitoring ? "Pause automatic scanning" : "Scan every few seconds and extract ready archives")
                .accessibilityLabel(model.isMonitoring ? "Stop monitoring" : "Start monitoring")
            }
        }
        .padding(16)
        .glassPanel()
    }

    private func folderPicker(
        title: String,
        url: URL?,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .sectionLabel()

            HStack(spacing: 9) {
                Image(systemName: icon)
                    .frame(width: 18)
                    .foregroundStyle(url == nil ? Color.secondary : teal)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(url?.lastPathComponent ?? "Choose a folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(url == nil ? Color.secondary : Color.primary)
                    if let url {
                        Text(url.deletingLastPathComponent().path)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: action) {
                    Image(systemName: "ellipsis")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .disabled(model.controlsAreLocked)
                .help("Choose the \(title.lowercased()) folder")
                .accessibilityLabel("Choose the \(title.lowercased()) folder")
            }
            .padding(.horizontal, 10)
            .frame(height: 43)
            .background(Color.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var queuePanel: some View {
        VStack(spacing: 0) {
            panelHeader(
                title: "Archive Queue",
                subtitle: model.queueSummary,
                icon: "list.bullet.rectangle"
            )

            Divider().overlay(Color.white.opacity(0.1))

            if model.queue.isEmpty {
                emptyQueue
            } else {
                queueTable
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassPanel()
    }

    private var queueTable: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("ARCHIVE").frame(maxWidth: .infinity, alignment: .leading)
                Text("SIZE").frame(width: 70, alignment: .trailing)
                Text("READINESS").frame(width: 92, alignment: .leading)
                Text("STATUS").frame(width: 92, alignment: .leading)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.1))

            List(model.queue) { archive in
                HStack(spacing: 10) {
                    HStack(spacing: 9) {
                        Image(systemName: "doc.zipper")
                            .foregroundStyle(archive.status.color(teal: teal, amber: amber))
                            .accessibilityHidden(true)
                        Text(archive.name)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(archive.formattedSize)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 70, alignment: .trailing)

                    Label(archive.readiness.title, systemImage: archive.readiness.icon)
                        .foregroundStyle(archive.readiness.color(teal: teal, amber: amber))
                        .frame(width: 92, alignment: .leading)

                    Label(archive.status.title, systemImage: archive.status.icon)
                        .foregroundStyle(archive.status.color(teal: teal, amber: amber))
                        .frame(width: 92, alignment: .leading)
                }
                .font(.caption)
                .padding(.vertical, 5)
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(archive.accessibilityDescription)
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }

    private var emptyQueue: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(teal)
                .accessibilityHidden(true)
            Text(model.sourceURL == nil ? "Choose a ZIP inbox" : "No archives found")
                .font(.headline)
            Text(model.sourceURL == nil
                 ? "Select the folder where Google Drive downloads arrive."
                 : "New archives will appear here after the next scan.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .accessibilityElement(children: .combine)
    }

    private var historyPanel: some View {
        VStack(spacing: 0) {
            panelHeader(
                title: "Recent Extractions",
                subtitle: model.history.isEmpty ? "No activity yet" : "Latest first",
                icon: "clock.arrow.circlepath"
            )

            Divider().overlay(Color.white.opacity(0.1))

            if model.history.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "clock")
                        .font(.system(size: 27, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Completed extractions and errors will appear here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 220)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                List(model.history) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 7) {
                            Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "exclamationmark.octagon.fill")
                                .foregroundStyle(entry.succeeded ? teal : Color.red)
                                .accessibilityHidden(true)
                            Text(entry.archiveName)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(entry.formattedDate)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }

                        if entry.succeeded {
                            HStack(spacing: 10) {
                                Label("\(entry.fileCount) files", systemImage: "doc.on.doc")
                                Label("\(entry.collisionCount) collisions", systemImage: "arrow.triangle.branch")
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        } else if let message = entry.errorMessage {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                    .padding(.vertical, 5)
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(entry.accessibilityDescription)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxHeight: .infinity)
        .glassPanel()
    }

    private func panelHeader(title: String, subtitle: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(teal)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.operation.showsProgress {
                ProgressView()
                    .controlSize(.small)
                    .help(model.operation.title)
                    .accessibilityLabel(model.operation.title)
            }
        }
        .padding(.horizontal, 15)
        .frame(height: 58)
    }

    private var monitoringBinding: Binding<Bool> {
        Binding(
            get: { model.isMonitoring },
            set: { model.setMonitoring($0) }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.dismissError() } }
        )
    }

    private var statusColor: Color {
        switch model.operation {
        case .extracting: return amber
        case .scanning: return teal
        case .idle: return model.isMonitoring ? teal : .secondary
        }
    }
}

private extension View {
    func sectionLabel() -> some View {
        font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

private extension FolderFlowViewModel.QueueReadiness {
    func color(teal: Color, amber: Color) -> Color {
        switch self {
        case .ready: return teal
        case .stabilizing: return amber
        case .unknown: return .secondary
        }
    }
}

private extension FolderFlowViewModel.QueueStatus {
    func color(teal: Color, amber: Color) -> Color {
        switch self {
        case .ready, .completed: return teal
        case .extracting: return amber
        case .failed: return .red
        case .waiting: return .secondary
        }
    }
}
