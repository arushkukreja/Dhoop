import Foundation

/// Strap identity and status decoded from the WHOOP 5.0 / MG GET_HELLO reply.
///
/// Layout follows NOOP's protocol notes (docs/PROTOCOL_TRANSPORT.md, "Hello — command 145"),
/// documented for firmware 50.42.1.0. Only the fields an app needs are exposed; identity
/// blocks are deliberately not surfaced.
public struct WhoopHelloInfo: Sendable, Equatable {
    public let revision: UInt8
    /// Battery charge in percent, or nil when the strap reported zero.
    public let batteryPercent: Double?
    /// Strap clock at the time of the reply.
    public let strapClock: Date
    /// Firmware version, for example "50.43.2.0".
    public let firmwareVersion: String
    /// Preparation status bits; non-zero means some fields could not be filled.
    public let preparationStatus: UInt32

    init?(body: Data) {
        guard body.count >= 107 else { return nil }
        let b = Data(Array(body)) // re-base indices at 0
        revision = b[0]
        let battery = b.readUInt32LE(at: 1)
        batteryPercent = battery == 0 ? nil : min(Double(battery) / 10.0, 100)
        strapClock = Date(timeIntervalSince1970: TimeInterval(b.readUInt32LE(at: 6)))
        let suffix = b.readUInt32LE(at: 94)
        firmwareVersion = "\(b[91]).\(b[92]).\(b[93]).\(suffix)"
        preparationStatus = b.readUInt32LE(at: 103)
    }
}

public struct WhoopDeviceInformation: Sendable, Equatable {
    public let model: String?
    public let firmwareRevision: String?
    public let hardwareRevision: String?
    public let batteryPercent: Double?
    public let isCharging: Bool?
    /// True when the strap speaks the WHOOP 5.0 / MG ("Maverick") transport.
    public let isGen5: Bool
}

public extension WhoopBleClient {
    /// Standard Device Information Service values and battery state cached by the connection.
    var deviceInformation: WhoopDeviceInformation {
        connectionManagerSnapshot()
    }

    /// Enables or disables the strap's standard Bluetooth heart-rate profile (a setting kept on the strap).
    func setStandardHeartRateProfile(_ on: Bool) async throws {
        try await setHeartRateProfileBody(on)
    }

    /// Reads the strap's own clock (WHOOP 5.0 / MG). A clock far from now means it was never set or lost power.
    func readStrapClock() async throws -> Date {
        let body = try await clockBody()
        guard body.count >= 5 else {
            throw WhoopBleAlarmError.invalidResponse(command: WhoopBleAlarmCommand.getClock.rawValue)
        }
        let b = Data(Array(body))
        return Date(timeIntervalSince1970: TimeInterval(b.readUInt32LE(at: 1)))
    }

    /// Sets the strap's clock to `date` (whole seconds), as the official app does on connect.
    func setStrapClock(to date: Date = .now) async throws {
        try await setClockBody(epoch: UInt32(max(0, date.timeIntervalSince1970)))
    }

    /// Asks a connected WHOOP 5.0 / MG strap for its hello record (firmware version, battery).
    /// Throws `WhoopBleAlarmError.unsupportedTransport` on WHOOP 4.0.
    func readHello() async throws -> WhoopHelloInfo {
        let body = try await helloBody()
        guard let info = WhoopHelloInfo(body: body) else {
            throw WhoopBleAlarmError.invalidResponse(command: WhoopBleAlarmCommand.hello.rawValue)
        }
        return info
    }
}
