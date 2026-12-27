import BackgroundTasks
import SwiftData
import SwiftUI

@main
struct OpenBandApp: App {
    @State private var band: BandManager
    @Environment(\.scenePhase) private var scenePhase
    /// Also listed in Config/Info.plist.
    nonisolated static let checkID = "local.openband.app.check"
    let container: ModelContainer

    init() {
        Settings.register()
        Settings.removeFutureSleep()
        MainActor.assumeIsolated { Reminders.shared.start() }
        let manager = BandManager()
        _band = State(initialValue: manager)
        let schema = Schema([MinuteSample.self, HRVReading.self, Marker.self, DaySummary.self, ImportedWorkout.self, JournalQuestion.self, JournalAnswer.self])
        do {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-demoHistory") {
                container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                MainActor.assumeIsolated { DemoHistory.fill(container.mainContext) }
                return
            }
            #endif
            container = try ModelContainer(for: schema)
        } catch {
            fatalError("Could not open the local database: \(error)")
        }
        // Wire storage and reconnect here, not in a view's onAppear: when iOS relaunches the app in
        // the background (Bluetooth restoration) no window appears, but recording must still work.
        MainActor.assumeIsolated {
            manager.attach(container.mainContext)
            manager.resume()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(band)
                .onAppear { band.attach(container.mainContext) }
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { band.reconnectIfSilent() }
            if phase == .background { Self.scheduleCheck() }
        }
        // iOS wakes the app now and then, even after closing it, to check the strap is still recording.
        .backgroundTask(.appRefresh(Self.checkID)) {
            Self.scheduleCheck()
            await band.backgroundCheck()
        }
    }

    nonisolated static func scheduleCheck() {
        let request = BGAppRefreshTaskRequest(identifier: checkID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do { try BGTaskScheduler.shared.submit(request) } catch { print("[check] not scheduled: \(error)") }
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var reminders = Reminders.shared
    @AppStorage(Settings.askedAgeKey) private var askedAge = false
    @AppStorage(RootTab.key) private var tab = RootTab.today.rawValue
    @AppStorage(Settings.ageKey) private var age = 0
    @AppStorage(Settings.maxHRSeenKey) private var maxSeen = 0
    @AppStorage(Settings.maxHROverrideKey) private var maxOverride = 0
    @AppStorage(Settings.sleepNeedKey) private var sleepNeed = 8 * 60
    @AppStorage(Settings.sleepOverrideRevisionKey) private var overrideRevision = 0

    var body: some View {
        TabView(selection: $tab) {
            TodayView().tabItem { Label("Today", systemImage: "heart.text.square") }.tag(RootTab.today.rawValue)
            TrendsView().tabItem { Label("Trends", systemImage: "chart.xyaxis.line") }.tag(RootTab.trends.rawValue)
            JournalView().tabItem { Label("Journal", systemImage: "book.closed") }.tag(RootTab.journal.rawValue)
            DeviceView().tabItem { Label("Band", systemImage: "applewatch.radiowaves.left.and.right") }.tag(RootTab.band.rawValue)
        }
        .onAppear { if tab == RootTab.sleep.rawValue { tab = RootTab.today.rawValue } }
        .task(id: scenePhase) {
            guard scenePhase == .active, askedAge else { return }
            await reminders.requestPermission()
            reminders.checkJournal(context)
        }
        .sheet(item: Binding(get: { reminders.journalDay.map(JournalPrompt.init) },
                             set: { reminders.journalDay = $0?.day })) { prompt in
            JournalPromptSheet(day: prompt.day)
                .onAppear { reminders.journalShown() }
        }
        .task {
            // WHOOP export files copied into Files › On My iPhone › Dhoop are picked up here.
            HistoryImport.importInbox(context: context)
        }
        .task(id: "\(age)-\(maxOverride)-\(sleepNeed)-\(overrideRevision)") {
            refreshSummaries()
        }
        // The app stays alive for days while recording, so launch alone isn't enough:
        // also pick up finished days whenever it is opened and when the date changes.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshSummaries() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            refreshSummaries()
        }
        .sheet(isPresented: Binding(get: { !askedAge }, set: { if !$0 { askedAge = true } })) {
            AgeSheet()
                .presentationDetents([.medium])
                .presentationBackground(Theme.card)
        }
    }

    /// Builds a summary for each finished day (sleep, readiness, effort) that Trends and baselines read.
    /// Days that already have one are skipped, so calling this often is cheap.
    private func refreshSummaries() {
        Analysis.refreshSummaries(context, maxHR: Settings.maxHR(age: age, seen: maxSeen, override: maxOverride), baselineNeed: sleepNeed)
    }
}

/// First-launch question used for heart-rate zones.
private struct AgeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Settings.ageKey) private var age = 0
    @State private var picked = 30

    var body: some View {
        VStack(spacing: 16) {
            Text("How old are you?").font(.title2.bold())
            Text("Sets your heart-rate zones. Stays on this iPhone.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Picker("Age", selection: $picked) {
                ForEach(13...100, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.wheel)
            .frame(height: 120)
            Button {
                age = picked
                dismiss()
            } label: {
                Text("Continue").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .foregroundStyle(Theme.onAccent)
            SecondaryButton(title: "Skip") { dismiss() }
        }
        .padding(24)
    }
}
