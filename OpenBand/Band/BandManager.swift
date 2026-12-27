import Foundation
import Observation
import SwiftData
import UIKit
import WhoopBLE

struct HeartPoint: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let bpm: Int
}

struct BeatInterval {
    let date: Date
    let ms: Double
}

/// Owns the strap connection and every live number the UI shows.
///
/// Streams consumed from the strap:
/// - realtime samples: heart rate, R-R interval, orientation quaternion, 18 raw optical bytes
/// - IMU samples (when motion recording is on): ~100 Hz accelerometer + gyroscope
/// - alarm / event channel: alarm scheduled, fired, cleared, haptics, double-tap
/// - GET_HELLO + Device Information + Battery services: firmware, battery, charging, model, strap clock
@MainActor
@Observable
final class BandManager {
    enum Status: Equatable {
        case disconnected
        case searching
        case connecting
        case streaming
        case failed(String)

        var label: String {
            switch self {
            case .disconnected: "Not connected"
            case .searching: "Looking for your strap…"
            case .connecting: "Connecting…"
            case .streaming: "Live"
            case .failed(let message): message
            }
        }
    }

    // MARK: Live state

    private(set) var status: Status = .disconnected
    private(set) var deviceName: String?
    private(set) var heartRate: Int?
    private(set) var lastSampleAt: Date?
    private(set) var recentHeart: [HeartPoint] = []
    private(set) var recentIntervals: [BeatInterval] = []
    private(set) var hello: WhoopHelloInfo?
    private(set) var helloError: String?
    private(set) var info: WhoopDeviceInformation?
    private(set) var isDemo = false
    private(set) var beatTick = 0

    /// Latest orientation from the realtime stream.
    private(set) var orientation: Orientation?
    /// Latest 18 raw optical (PPG) bytes; format only partly understood, shown for inspection.
    private(set) var opticalBytes = Data()
    /// Realtime samples received in the last full second.
    private(set) var realtimeRate = 0
    /// Accelerometer / gyro snapshot, refreshed every second while the IMU streams.
    private(set) var motion = MotionAccumulator.Live()
    private(set) var imuStreaming = false
    private(set) var imuError: String?

    /// RMSSD over the last 60 seconds of clean beats.
    var liveRMSSD: Double? {
        let cutoff = Date().addingTimeInterval(-60)
        return HRVMath.rmssd(HRVMath.clean(recentIntervals.filter { $0.date >= cutoff }.map(\.ms)))
    }

    /// Share of beats in the last minute that passed the artefact filter.
    var signalQuality: Double? {
        let cutoff = Date().addingTimeInterval(-60)
        let raw = recentIntervals.filter { $0.date >= cutoff }.map(\.ms)
        guard raw.count >= 10 else { return nil }
        return Double(HRVMath.clean(raw).count) / Double(raw.count)
    }

    /// The Device Information firmware string on 5.0 / MG straps is not the strap firmware
    /// (it read 3.30.5.0), so only the status reply's version is shown there.
    var firmwareVersion: String? { hello?.firmwareVersion ?? (info?.isGen5 == true ? nil : info?.firmwareRevision) }

    /// On 5.0 / MG straps the standard Bluetooth battery level is a placeholder (it read 94% on a
    /// strap at 21%), so only the strap's own status reply is trusted there.
    var batteryPercent: Double? {
        if isDemo { return 82 }
        if let h = hello?.batteryPercent { return h }
        return info?.isGen5 == true ? nil : info?.batteryPercent
    }
    var isCharging: Bool { info?.isCharging == true }

    /// Seconds the strap's clock is ahead of the phone (from the hello record).
    private(set) var clockOffset: TimeInterval?

    /// Firmware lines reported to withhold stored data without a WHOOP-signed membership token.
    var firmwareIsRestricted: Bool {
        guard let v = hello?.firmwareVersion else { return false }
        return v.hasPrefix("50.43.")
    }

    // MARK: Alarm

    private(set) var alarmDate: Date?
    private(set) var alarmError: String?
    private(set) var alarmFiredAt: Date?
    private(set) var lastDoubleTap: Date?

    // MARK: Private

    private let client = WhoopBleClient()
    private let motionAccumulator = MotionAccumulator()
    private var streamTask: Task<Void, Never>?
    private var imuTask: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var standardHRTask: Task<Void, Never>?
    /// Last time the WHOOP-specific realtime stream delivered a sample.
    private var lastProprietaryAt = Date.distantPast
    private var monitorTask: Task<Void, Never>?
    private var lastSeenState: WhoopBleClientState?
    private var stateSince = Date()
    private var lastRetryAt = Date.distantPast
    private var context: ModelContext?
    private var minuteBucket: (start: Date, bpms: [Int], rr: [Double], turn: Double)?
    private var lastOrientationForTurn: Orientation?
    private var rateCounter = 0
    private var rateSecond = 0

    /// Outcome of the last heart-rate broadcast change, shown in diagnostics.
    private(set) var broadcastResult: String?

    /// Turns the strap's standard heart-rate profile on or off (a setting stored on the strap).
    func setHeartRateBroadcast(_ on: Bool) async {
        guard !isDemo, status == .streaming else { return }
        do {
            try await client.setStandardHeartRateProfile(on)
            broadcastResult = "heart-rate broadcast \(on ? "on" : "off"): strap accepted"
        } catch {
            broadcastResult = "heart-rate broadcast \(on ? "on" : "off") failed: " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
        print("[broadcast] \(broadcastResult ?? "")")
    }

    /// Outcome of the last "Set strap clock" attempt, shown in diagnostics.
    private(set) var clockResult: String?
    private(set) var clockBusy = false

    /// Reads the strap clock, sets it to the phone's time and reads it back.
    func syncStrapClock() async {
        guard !isDemo, status == .streaming, !clockBusy else { return }
        clockBusy = true
        defer { clockBusy = false }
        func fmt(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .standard) }
        do {
            let before = try await client.readStrapClock()
            var lines = ["strap clock was \(fmt(before))"]
            try await client.setStrapClock(to: .now)
            let after = try await client.readStrapClock()
            lines.append("now \(fmt(after)) (phone \(fmt(.now)))")
            clockResult = lines.joined(separator: "; ")
            clockOffset = after.timeIntervalSinceNow
        } catch {
            clockResult = "failed: " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Raw counters from the BLE layer, for the Band tab's diagnostics section.
    var diagnostics: WhoopBleDiagnostics { client.diagnostics }

    /// Plain-text report: app state plus what the strap has sent and acknowledged.
    func diagnosticsReport() -> String {
        var lines = [
            "app status: \(status.label)",
            "strap: \(deviceName ?? "—")   firmware: \(hello?.firmwareVersion ?? "—")   battery: \(batteryPercent.map { "\(Int($0))%" } ?? "—")",
            "hello status bits: \(hello.map { String($0.preparationStatus) } ?? "—")   charging: \(isCharging)",
            "strap clock offset: \(clockOffset.map { "\(Int($0)) s" } ?? "—")",
            "heart rate: \(heartRate.map(String.init) ?? "none")   realtime rate: \(realtimeRate)/s   motion: \(imuStreaming)",
        ]
        if let helloError { lines.append("hello error: \(helloError)") }
        if let clockResult { lines.append("clock sync: \(clockResult)") }
        if let broadcastResult { lines.append(broadcastResult) }
        lines.append("heart rate source: \(usingStandardHeartRate ? "standard service" : "WHOOP stream")")
        lines.append(diagnostics.report)
        return lines.joined(separator: "\n")
    }

    func attach(_ context: ModelContext) {
        self.context = context
    }

    // MARK: Connection

    func connect() {
        guard status != .searching, status != .connecting else { return }
        stopDemo()
        UserDefaults.standard.set(true, forKey: Settings.wantsConnectionKey)
        startMonitor() // keeps retrying if the first attempt fails
        Task { await runConnect() }
    }

    private var wantsConnection: Bool { UserDefaults.standard.bool(forKey: Settings.wantsConnectionKey) }
    private var savedStrapID: UUID? { UserDefaults.standard.string(forKey: Settings.strapIDKey).flatMap(UUID.init(uuidString:)) }
    /// True once streams, motion, hello and alarm have been set up for the current connection.
    private var adopted = false

    /// Called at launch (including background relaunches by iOS). Re-attaches to the last strap
    /// and starts listening immediately, so nothing needs a tap after the app restarts.
    func resume() {
        guard !isDemo, wantsConnection, status == .disconnected else { return }
        client.prepare()
        guard let id = savedStrapID else { connect(); return }
        deviceName = UserDefaults.standard.string(forKey: Settings.strapNameKey)
        status = .connecting
        startStreamConsumer()
        startEventConsumer()
        startStandardHeartRateConsumer()
        startMonitor()
        client.resumeConnection(to: id)
        stayAwake()
    }

    // MARK: Recovery

    private var wakeTask: UIBackgroundTaskIdentifier = .invalid
    private let startedAt = Date()
    private var chargingWhenArmed = false

    /// Asks iOS for up to ~30 s before pausing the app, so a reconnect started in the background can
    /// finish. Paused halfway, it stays stuck until the app is opened. Ends once data is streaming.
    private func stayAwake() {
        guard wakeTask == .invalid else { return }
        wakeTask = UIApplication.shared.beginBackgroundTask(withName: "strap-reconnect") { [weak self] in
            MainActor.assumeIsolated { self?.allowSleep() }
        }
    }

    private func allowSleep() {
        guard wakeTask != .invalid else { return }
        let id = wakeTask
        wakeTask = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    /// Seconds since the strap last sent a heart rate (or since launch, if it hasn't yet).
    private var silence: TimeInterval { Date().timeIntervalSince(lastSampleAt ?? startedAt) }

    /// Starts a fresh connection when nothing has arrived for `limit` seconds, whatever the current
    /// connection claims. Safe to call often: it leaves a working or just-started connection alone.
    func reconnectIfSilent(limit: TimeInterval = 120) {
        guard !isDemo, wantsConnection, status != .searching, silence > limit,
              Date().timeIntervalSince(lastRetryAt) > 20, Date().timeIntervalSince(startedAt) > 20 else { return }
        guard let id = savedStrapID else { connect(); return }
        print("[connect] nothing received for \(Int(silence)) s in state \(client.state), reconnecting")
        lastRetryAt = Date()
        adopted = false
        status = .connecting
        stayAwake()
        client.disconnect()
        client.resumeConnection(to: id)
    }

    /// Run by iOS every so often while the app is in the background.
    func backgroundCheck() async {
        // Launched just for this check: resume() is already connecting, so only wait for data.
        if lastSampleAt != nil { reconnectIfSilent() }
        for _ in 0..<20 {
            if Task.isCancelled || lastSampleAt.map({ Date().timeIntervalSince($0) < 20 }) == true { return }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Finishes setting up a connection that the library established by itself (resume, restore, reconnect).
    private func adoptConnection() async {
        guard !adopted, !isDemo else { return }
        adopted = true
        status = .streaming
        startStreamConsumer()
        startEventConsumer()
        startStandardHeartRateConsumer()
        do {
            try await client.startRealtimeStreaming()
            if UserDefaults.standard.bool(forKey: Settings.motionKey) { await startMotion() }
        } catch {
            adopted = false
            status = .failed(error.localizedDescription)
            return
        }
        await refreshHello()
        await syncAlarm()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-enableHRBroadcast") { await setHeartRateBroadcast(true) }
        #endif
    }

    private func runConnect() async {
        status = .searching
        helloError = nil
        guard let device = await client.discover() else {
            status = .failed(client.isBluetoothAvailable
                ? "No strap found. Close the WHOOP app, keep the strap close, and try again."
                : "Bluetooth is off or not allowed for Dhoop.")
            return
        }
        deviceName = device.name
        status = .connecting
        do {
            try await client.connect(to: device)
            UserDefaults.standard.set(device.id.uuidString, forKey: Settings.strapIDKey)
            UserDefaults.standard.set(device.name, forKey: Settings.strapNameKey)
            adopted = true
            startStreamConsumer()
            startEventConsumer()
        startStandardHeartRateConsumer()
            try await client.startRealtimeStreaming()
            status = .streaming
            startMonitor()
            if UserDefaults.standard.bool(forKey: Settings.motionKey) { await startMotion() }
            await refreshHello()
            await syncAlarm()
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func disconnect() {
        UserDefaults.standard.set(false, forKey: Settings.wantsConnectionKey)
        Reminders.shared.stoppedOnPurpose()
        allowSleep()
        adopted = false
        stopDemo()
        monitorTask?.cancel()
        streamTask?.cancel()
        imuTask?.cancel()
        eventTask?.cancel()
        standardHRTask?.cancel()
        Task {
            await client.stopStreaming()
            client.disconnect()
        }
        flushMinute()
        imuStreaming = false
        status = .disconnected
        heartRate = nil
    }

    func refreshHello() async {
        guard !isDemo else { return }
        info = client.deviceInformation
        do {
            let h = try await client.readHello()
            hello = h
            print("[hello] battery=\(h.batteryPercent.map { "\($0)%" } ?? "-") firmware=\(h.firmwareVersion) status=\(h.preparationStatus)")
            clockOffset = h.strapClock.timeIntervalSinceNow
            helloError = nil
            if !isDemo, let percent = h.batteryPercent {
                Reminders.shared.batteryChanged(percent: Double(percent), charging: info?.isCharging)
            }
        } catch {
            helloError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            print("[hello] failed: \(helloError ?? "")")
        }
    }

    // MARK: Motion (IMU)

    /// Turns the 100 Hz accelerometer/gyro stream on or off. Needed for sleep; costs strap battery.
    func setMotion(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Settings.motionKey)
        guard status == .streaming, !isDemo else { return }
        Task {
            if on {
                await startMotion()
            } else {
                imuTask?.cancel()
                imuStreaming = false
                await client.stopStreaming()
                try? await client.startRealtimeStreaming()
            }
        }
    }

    private func startMotion() async {
        imuTask?.cancel()
        motionAccumulator.reset()
        let stream = client.imuSamples()
        let acc = motionAccumulator
        imuTask = Task.detached {
            for await sample in stream {
                if Task.isCancelled { return }
                acc.add(sample)
            }
        }
        do {
            try await client.startImuStreaming()
            imuStreaming = true
            imuError = nil
        } catch {
            imuStreaming = false
            imuError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Streams

    private func startStreamConsumer() {
        streamTask?.cancel()
        let stream = client.realtimeSamples()
        streamTask = Task { [weak self] in
            for await sample in stream {
                guard let self else { return }
                self.lastProprietaryAt = Date()
                self.ingest(
                    bpm: Int(sample.heartRate),
                    rrMs: Double(sample.rrIntervalMs),
                    orientation: Orientation(w: sample.quaternionW, x: sample.quaternionX, y: sample.quaternionY, z: sample.quaternionZ),
                    optical: sample.opticalBytes
                )
            }
        }
    }

    /// Fallback source: the strap's standard Heart Rate service, used only while the WHOOP stream is silent.
    private func startStandardHeartRateConsumer() {
        standardHRTask?.cancel()
        let stream = client.standardHeartRateSamples()
        standardHRTask = Task { [weak self] in
            for await sample in stream {
                guard let self else { return }
                guard Date().timeIntervalSince(self.lastProprietaryAt) > 10, sample.bpm > 0 else { continue }
                self.usingStandardHeartRate = true
                self.ingest(bpm: sample.bpm, rrMs: sample.rrIntervalsMs.first ?? 0)
                for rr in sample.rrIntervalsMs.dropFirst() { self.ingest(bpm: 0, rrMs: rr) }
            }
        }
    }

    /// True while heart rate is coming from the standard service instead of the WHOOP stream.
    private(set) var usingStandardHeartRate = false

    private func startEventConsumer() {
        eventTask?.cancel()
        let events = client.alarmEvents()
        eventTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.handle(event)
            }
        }
    }

    private func handle(_ event: WhoopBleAlarmEvent) {
        switch event.kind {
        case .doubleTap:
            lastDoubleTap = event.timestamp
            if UserDefaults.standard.bool(forKey: Settings.doubleTapKey), let context {
                context.insert(Marker(date: Date()))
                try? context.save()
            }
        case .fired, .hapticsFired:
            alarmFiredAt = Date()
            alarmDate = nil
            // The strap holds one wake time: arm tomorrow's straight away.
            Task { await armAlarmIfEnabled() }
        case .cleared:
            alarmDate = nil
        case .scheduled, .hapticsTerminated:
            break
        }
    }

    /// Polls connection state and battery; the library reconnects on its own.
    private func startMonitor() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.motion = self.motionAccumulator.snapshot
                tick += 1
                guard tick % 5 == 0 else { continue }
                if !self.isDemo {
                    let state = self.client.state
                    if state == .streaming || state == .ready {
                        self.allowSleep()
                        // Connected but silent: the link may be dead. A strap that is just off the
                        // wrist looks the same, so don't try more than every 10 minutes.
                        if Date().timeIntervalSince(self.lastRetryAt) > 600 { self.reconnectIfSilent(limit: 300) }
                        // No heart rate is expected on the charger, so give that longer before alerting.
                        if self.isCharging != self.chargingWhenArmed { self.armStoppedAlert() }
                        if self.status != .streaming { self.status = .streaming }
                        if self.wantsConnection, !self.adopted { await self.adoptConnection() }
                    } else {
                        if self.status == .streaming { self.status = .connecting }
                        self.adopted = false
                        // A plain pending connect survives the app being paused; a half-done one doesn't.
                        if self.wantsConnection, state != .connecting, state != .idle { self.stayAwake() }
                        // A pending connect can hang forever (seen after a background relaunch:
                        // stuck on "Connecting…" for minutes while a fresh connect took <1 s).
                        // If the library makes no progress, cancel and re-issue it.
                        if state != self.lastSeenState { self.lastSeenState = state; self.stateSince = Date() }
                        let retryable = state == .idle || state == .connecting || state == .discoveringServices || state == .subscribing
                        let userBusy = self.status == .searching
                        if self.wantsConnection, retryable, !userBusy,
                           Date().timeIntervalSince(self.stateSince) > 20,
                           Date().timeIntervalSince(self.lastRetryAt) > 20 {
                            self.lastRetryAt = Date()
                            if let id = self.savedStrapID {
                                print("[connect] no progress in state \(state) for 20 s, retrying")
                                self.status = .connecting
                                self.client.disconnect()
                                self.client.resumeConnection(to: id)
                            } else if state == .idle {
                                self.connect()
                            }
                        }
                    }
                    self.info = self.client.deviceInformation
                    if tick % 300 == 0 { await self.refreshHello() } // every ~5 minutes
                    if tick % 60 == 0, let context = self.context { Reminders.shared.checkJournal(context) }
                }
                self.flushMinuteIfStale()
            }
        }
    }

    // MARK: Samples

    private func ingest(bpm: Int, rrMs: Double, orientation q: Orientation? = nil, optical: Data? = nil) {
        let now = Date()
        lastSampleAt = now
        let sec = Int(now.timeIntervalSince1970)
        if sec != rateSecond { realtimeRate = rateCounter; rateCounter = 0; rateSecond = sec }
        rateCounter += 1
        if let optical, !optical.isEmpty { opticalBytes = optical }
        if bpm > 0 {
            heartRate = bpm
            recentHeart.append(HeartPoint(date: now, bpm: bpm))
            let cutoff = now.addingTimeInterval(-15 * 60)
            if let first = recentHeart.first, first.date < cutoff {
                recentHeart.removeAll { $0.date < cutoff }
            }
        }
        if rrMs > 0 {
            beatTick &+= 1
            recentIntervals.append(BeatInterval(date: now, ms: rrMs))
            let cutoff = now.addingTimeInterval(-5 * 60)
            if let first = recentIntervals.first, first.date < cutoff {
                recentIntervals.removeAll { $0.date < cutoff }
            }
        }
        var turn = 0.0
        if let q, q.isValid {
            if let last = lastOrientationForTurn { turn = q.degrees(to: last) }
            lastOrientationForTurn = q
            orientation = q
        }
        addToMinute(now: now, bpm: bpm, rrMs: rrMs, turn: turn)
    }

    private func addToMinute(now: Date, bpm: Int, rrMs: Double, turn: Double) {
        let start = Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now
        if let bucket = minuteBucket, bucket.start != start { flushMinute() }
        if minuteBucket == nil { minuteBucket = (start, [], [], 0) }
        if bpm > 0 { minuteBucket?.bpms.append(bpm) }
        if rrMs > 0 { minuteBucket?.rr.append(rrMs) }
        minuteBucket?.turn += turn
    }

    private func flushMinuteIfStale() {
        guard let bucket = minuteBucket, Date().timeIntervalSince(bucket.start) > 70 else { return }
        flushMinute()
    }

    private func flushMinute() {
        guard let bucket = minuteBucket else { return }
        minuteBucket = nil
        let motion = motionAccumulator.takeMinute(bucket.start)
        guard !isDemo, let context, bucket.bpms.count >= 5 else { return }
        let avg = Double(bucket.bpms.reduce(0, +)) / Double(bucket.bpms.count)
        let start = bucket.start
        let existing = try? context.fetch(FetchDescriptor<MinuteSample>(predicate: #Predicate { $0.start == start }))
        if let row = existing?.first { context.delete(row) }
        let clean = HRVMath.clean(bucket.rr)
        let sample = MinuteSample(
            start: bucket.start,
            avgHR: avg,
            minHR: bucket.bpms.min() ?? 0,
            maxHR: bucket.bpms.max() ?? 0,
            beatCount: bucket.rr.count,
            rmssd: HRVMath.rmssd(clean)
        )
        sample.cleanBeatCount = clean.count
        sample.rrData = MinuteSample.encode(bucket.rr)
        sample.activity = motion?.activity
        sample.stillSeconds = motion?.stillSeconds
        sample.orientationChange = bucket.turn
        context.insert(sample)
        try? context.save()
        armStoppedAlert()

        // Raise the max-HR estimate when a believable higher value is recorded.
        let peak = sample.maxHR
        let seen = UserDefaults.standard.integer(forKey: Settings.maxHRSeenKey)
        if peak > seen, peak <= 220, avg > 0.8 * Double(peak) {
            UserDefaults.standard.set(peak, forKey: Settings.maxHRSeenKey)
        }
    }

    /// Pushes back the "stopped recording" alert; it only fires if nothing pushes it back again.
    private func armStoppedAlert() {
        chargingWhenArmed = isCharging
        Reminders.shared.recording(charging: chargingWhenArmed)
    }

    // MARK: Alarm

    /// Reads the strap's programmed wake time, then arms one if the user wants it and none is set.
    func syncAlarm() async {
        guard !isDemo, status == .streaming else { return }
        do {
            alarmDate = try await client.scheduledAlarm()
        } catch {
            alarmDate = nil
        }
        if alarmDate == nil { await armAlarmIfEnabled() }
    }

    func armAlarmIfEnabled() async {
        let d = UserDefaults.standard
        guard d.bool(forKey: Settings.alarmOnKey) else { return }
        await setAlarm(minutes: d.integer(forKey: Settings.alarmMinutesKey))
    }

    func setAlarm(minutes: Int) async {
        UserDefaults.standard.set(minutes, forKey: Settings.alarmMinutesKey)
        UserDefaults.standard.set(true, forKey: Settings.alarmOnKey)
        let date = Settings.nextAlarmDate(minutes: minutes)
        if isDemo { alarmDate = date; return }
        guard status == .streaming else { return }
        do {
            try await client.setAlarm(at: date)
            alarmDate = date
            alarmError = nil
        } catch {
            alarmError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func clearAlarm() async {
        UserDefaults.standard.set(false, forKey: Settings.alarmOnKey)
        alarmDate = nil
        guard !isDemo, status == .streaming else { return }
        do {
            try await client.clearScheduledAlarm()
            alarmError = nil
        } catch {
            alarmError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func stopVibration() async {
        alarmFiredAt = nil
        guard !isDemo else { return }
        try? await client.stopAlarmVibration()
    }

    // MARK: Demo (simulator / no strap)

    private var demoTask: Task<Void, Never>?

    func startDemo() {
        disconnect()
        isDemo = true
        status = .streaming
        deviceName = "Demo strap"
        imuStreaming = true
        startMonitor()
        let acc = motionAccumulator
        demoTask = Task { [weak self] in
            var phase = 0.0
            while !Task.isCancelled {
                phase += 0.08
                let base = 62 + 6 * sin(phase / 6)
                let rr = 60000 / base + Double.random(in: -45...45)
                try? await Task.sleep(for: .milliseconds(Int(rr)))
                let wobble = Float(sin(phase) * 0.05)
                for i in 0..<Int(rr / 10) {
                    acc.add(WhoopImuSample(
                        timestampSeconds: 0, subSeconds: 0, sampleIndex: i, samplesInFrame: 100,
                        accelerometerX: 0.02 + Float.random(in: -0.004...0.004), accelerometerY: -0.1 + wobble * 0.1,
                        accelerometerZ: 0.99, gyroscopeX: 0.01, gyroscopeY: 0, gyroscopeZ: 0.02
                    ))
                }
                let q = Orientation(w: cos(wobble), x: sin(wobble), y: 0, z: 0)
                self?.ingest(bpm: Int(60000 / rr), rrMs: rr, orientation: q, optical: Data((0..<18).map { _ in UInt8.random(in: 0...255) }))
            }
        }
    }

    private func stopDemo() {
        demoTask?.cancel()
        demoTask = nil
        if isDemo {
            isDemo = false
            monitorTask?.cancel()
            status = .disconnected
            heartRate = nil
            imuStreaming = false
            recentHeart = []
            recentIntervals = []
            minuteBucket = nil
            motionAccumulator.reset()
        }
    }
}
