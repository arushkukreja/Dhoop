import SwiftData
import SwiftUI

/// Band tab: the strap, a few settings, import and export, as a plain grouped list.
struct DeviceView: View {
    @Environment(BandManager.self) private var band
    @Environment(\.modelContext) private var context
    @AppStorage(Settings.motionKey) private var recordMotion = true
    @AppStorage(Settings.doubleTapKey) private var doubleTap = true
    @AppStorage(Settings.ageKey) private var age = 0
    @AppStorage(Settings.maxHRSeenKey) private var maxSeen = 0
    @AppStorage(Settings.maxHROverrideKey) private var maxOverride = 0
    @AppStorage(Settings.sleepNeedKey) private var sleepNeed = 8 * 60
    @State private var exportFiles: [URL] = []
    @State private var exportError: String?
    @State private var confirmDisconnect = false

    var body: some View {
        let streaming = band.status == .streaming
        let busy = band.status == .searching || band.status == .connecting
        let autoMax = Settings.maxHR(age: age, seen: maxSeen, override: 0)

        TabRoot {
            Page(title: "Band", subtitle: "Dhoop") {
                // Strap: what it is, whether it's live, and the one action that matters.
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(streaming ? Theme.accent : Theme.text3).frame(width: 7, height: 7)
                            Text(streaming ? "Connected" : band.status.label)
                                .lineLimit(1).minimumScaleFactor(0.85)
                        }
                        .font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2)
                        Text(band.deviceName ?? "WHOOP")
                            .font(.system(size: 22, weight: .semibold)).tracking(-0.3)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Spacer(minLength: 8)
                    if streaming {
                        QuietButton(title: "Disconnect", tint: Color(red: 1, green: 0.41, blue: 0.38)) { confirmDisconnect = true }
                    } else {
                        Button { band.connect() } label: {
                            Text(busy ? "Connecting…" : "Connect")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18).frame(height: 36)
                                .foregroundStyle(Theme.onAccent)
                                .background(Theme.accent, in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .disabled(busy)
                    }
                }
                .padding(.top, 26)

                if streaming {
                    GroupList(title: "Strap") {
                        GroupRow(title: "Battery", first: true) {
                            if let pct = band.batteryPercent {
                                HStack(spacing: 6) {
                                    if band.isCharging { Image(systemName: "bolt.fill").font(.caption).foregroundStyle(Theme.accent) }
                                    LevelBar(percent: Int(pct.rounded()))
                                }
                            } else { Text("—") }
                        }
                        GroupRow(title: "Firmware") { Text(band.firmwareVersion ?? "—") }
                        GroupRow(title: "Last data") {
                            Text(band.lastSampleAt.map { Date.now.timeIntervalSince($0) < 10 ? "just now" : $0.formatted(.relative(presentation: .named)) } ?? "waiting…")
                        }
                    }
                }

                GroupList(title: "Recording") {
                    GroupRow(title: "Motion sensor", sub: "Needed for sleep", first: true) {
                        Toggle("Motion sensor", isOn: Binding(get: { recordMotion }, set: { band.setMotion($0) })).labelsHidden()
                    }
                    GroupRow(title: "Double-tap marks") {
                        Toggle("Double-tap marks", isOn: $doubleTap).labelsHidden()
                    }
                }
                .tint(Theme.accent)

                GroupList(title: "You") {
                    GroupRow(title: "Age", first: true) {
                        Picker("Age", selection: $age) {
                            Text("Not set").tag(0)
                            ForEach(13...100, id: \.self) { Text("\($0)").tag($0) }
                        }
                    }
                    GroupRow(title: "Max heart rate") {
                        Picker("Max heart rate", selection: $maxOverride) {
                            Text("Auto · \(autoMax)").tag(0)
                            ForEach(Array(stride(from: 150, through: 220, by: 1)), id: \.self) { Text("\($0)").tag($0) }
                        }
                    }
                    GroupRow(title: "Sleep need") {
                        Picker("Sleep need", selection: $sleepNeed) {
                            ForEach(Array(stride(from: 6 * 60, through: 10 * 60, by: 15)), id: \.self) { Text(Format.hours($0)).tag($0) }
                        }
                    }
                }
                .tint(Theme.text2)

                ImportGroup()

                GroupList(title: "More", footer: exportError) {
                    if exportFiles.isEmpty {
                        Button {
                            do { exportFiles = try Exporter.export(context) } catch { exportError = error.localizedDescription }
                        } label: {
                            GroupRow(title: "Export as CSV", first: true) {
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text3)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        ShareLink(items: exportFiles) {
                            GroupRow(title: "Share \(exportFiles.count) files", first: true) {
                                Image(systemName: "square.and.arrow.up").foregroundStyle(Theme.accent)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    NavigationLink {
                        FAQView()
                    } label: {
                        GroupRow(title: "Questions") {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text3)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    NavigationLink {
                        AboutPage()
                    } label: {
                        GroupRow(title: "About Dhoop") {
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text3)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    DiagnosticsDropdown()
                }
            }
            .confirmationDialog("Disconnect the strap?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { band.disconnect() }
            } message: {
                Text("Nothing is recorded until you connect again.")
            }
        }
    }
}

/// Fills in past days from Apple Health or a WHOOP data export.
private struct ImportGroup: View {
    @Environment(\.modelContext) private var context
    @State private var pickingFile = false
    @State private var busy: HistoryImport.Source?
    @State private var message: String?
    @State private var failed = false
    @AppStorage(HistoryImport.lastMessageKey) private var lastAuto: String?

    var body: some View {
        GroupList(title: "Import history", footer: message ?? lastAuto) {
            Button { importHealth() } label: {
                GroupRow(title: "From Apple Health", sub: "Last year", first: true) {
                    if busy == .health { ProgressView() } else { chevron }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy != nil || !HistoryImport.healthAvailable)

            Button { pickingFile = true } label: {
                GroupRow(title: "From a WHOOP export", sub: "physiological_cycles.csv") {
                    if busy == .whoop { ProgressView() } else { chevron }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy != nil)
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.commaSeparatedText, .plainText, .text], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importWhoop(urls)
            case .failure(let error): show(error.localizedDescription, failed: true)
            }
        }
        .sensoryFeedback(.success, trigger: message) { _, _ in !failed && message != nil }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text3)
    }

    private func show(_ text: String, failed: Bool) {
        self.failed = failed
        message = text
    }

    private func importHealth() {
        busy = .health
        Task {
            defer { busy = nil }
            do {
                let days = try await HistoryImport.readHealth()
                let result = try HistoryImport.save(days, source: .health, context: context)
                show("Apple Health: " + result.summary, failed: false)
            } catch {
                show(error.localizedDescription, failed: true)
            }
        }
    }

    private func importWhoop(_ urls: [URL]) {
        busy = .whoop
        defer { busy = nil }
        do {
            let text = try HistoryImport.importWhoop(urls, context: context)
            show(text, failed: false)
        } catch {
            show(error.localizedDescription, failed: true)
        }
    }
}

private struct QuietButton: View {
    let title: String
    var tint: Color = .primary
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).frame(height: 36)
                .foregroundStyle(tint)
                .background(Theme.fill2, in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

private struct AboutPage: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("About Dhoop").font(.system(size: 34, weight: .semibold)).tracking(-0.9)
                SectionBlock(title: "What it is") {
                    Text("An unofficial app, not affiliated with WHOOP. It reads live data from a strap you own over Bluetooth and keeps everything on this iPhone.")
                        .foregroundStyle(Theme.text2).lineSpacing(3).padding(.top, 4)
                }
                SectionBlock(title: "Accuracy") {
                    Text("Every number is an estimate from heart rate, beat intervals and motion. It isn't medical advice.")
                        .foregroundStyle(Theme.text2).lineSpacing(3).padding(.top, 4)
                }
                SectionBlock(title: "Credits") {
                    Text("Bluetooth layer: WhoopBLE (MIT licence).")
                        .foregroundStyle(Theme.text2).lineSpacing(3).padding(.top, 4)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Live view of what the strap is sending, so "connected but no data" can be told apart from a locked strap.
private struct DiagnosticsDropdown: View {
    @Environment(BandManager.self) private var band
    @State private var copied = false
    @State private var open = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(Theme.spring) { open.toggle() }
            } label: {
                GroupRow(title: "Diagnostics", sub: "What the strap is sending") {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text3)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { rows }
        }
    }

    // Only built while expanded, so the once-a-second refresh costs nothing when closed.
    private var rows: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let d = band.diagnostics
            VStack(spacing: 0) {
                GroupRow(title: "Data frames") {
                    Text("\(d.dataNotifications)").monospacedDigit()
                        .foregroundStyle(d.dataNotifications == 0 ? Color.orange : Theme.accent)
                }
                GroupRow(title: "Last frame") {
                    Text(d.lastDataAt.map { $0.formatted(date: .omitted, time: .standard) } ?? "never")
                }
                GroupRow(title: "Standard HR service", sub: "\(d.standardHeartRateFrames) frames") {
                    Text(d.standardHeartRateStatus)
                        .foregroundStyle(d.standardHeartRateFrames > 0 ? Theme.accent : Theme.text2)
                }
                GroupRow(title: "Command replies") { Text("\(d.responses.count)").monospacedDigit() }
                GroupRow(title: "Resends") { Text("\(d.watchdogRetries)").monospacedDigit() }
                GroupRow(title: "Data channel") { Text(d.dataChannelNotifying ? "on" : "off") }
                GroupRow(title: "Strap state") { Text(d.state) }
                Button {
                    Task { await band.setHeartRateBroadcast(true) }
                } label: {
                    GroupRow(title: "Heart-rate broadcast: on", sub: band.broadcastResult ?? "Turns on the strap's standard HR profile") {
                        Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Theme.accent)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(band.status != .streaming)
                Button {
                    Task { await band.setHeartRateBroadcast(false) }
                } label: {
                    GroupRow(title: "Heart-rate broadcast: off", sub: "Reverts it") {
                        Image(systemName: "xmark.circle").foregroundStyle(Theme.text2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(band.status != .streaming)
                Button {
                    Task { await band.syncStrapClock() }
                } label: {
                    GroupRow(title: "Set strap clock", sub: band.clockResult ?? "Strap clock looks wrong") {
                        if band.clockBusy { ProgressView() } else { Image(systemName: "clock.arrow.2.circlepath").foregroundStyle(Theme.accent) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(band.clockBusy || band.status != .streaming)
                Button {
                    UIPasteboard.general.string = band.diagnosticsReport()
                    copied = true
                } label: {
                    GroupRow(title: copied ? "Copied" : "Copy report") {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").foregroundStyle(Theme.accent)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
