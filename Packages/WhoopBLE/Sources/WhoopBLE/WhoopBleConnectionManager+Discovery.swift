import CoreBluetooth

extension WhoopBleConnectionManager {
    func peripheralConnection(_ peripheral: CBPeripheral) -> any WhoopBlePeripheralConnection {
        WhoopBleCoreBluetoothPeripheral(peripheral, central: ensureCentralManager())
    }

    @discardableResult
    func ensureCentralManager() -> any WhoopBleCentralManaging {
        if let existing = centralManager {
            return existing
        }

        let manager = CBCentralManager(
            delegate: bleDelegate,
            queue: bleQueue,
            options: [
                CBCentralManagerOptionShowPowerAlertKey: false,
                CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier,
            ]
        )
        centralManager = manager
        return manager
    }

    func performFind(manager: any WhoopBleCentralManaging) {
        connectionDiagnostics.lastFindResult = nil
        if let peripheral = connectedPeripheral {
            let source: WhoopBleFindSource = peripheral.state == .connected ? .activeConnection : .retainedPeripheral
            finishFindSelection(peripheralId: peripheral.identifier, name: peripheral.name, source: source)
            return
        }

        NSLog("[WhoopBLE] performFind: checking already-connected peripherals")
        for serviceUUID in WhoopBleConstants.allServiceUUIDs {
            let connected = manager.retrieveConnectedPeripherals(withServices: [serviceUUID])
            if let peripheral = connected.first {
                NSLog("[WhoopBLE] performFind: found connected peripheral %@ (%@)",
                      peripheral.identifier.uuidString, peripheral.name ?? "unnamed")
                finishFindSelection(peripheralId: peripheral.identifier, name: peripheral.name, source: .systemConnected)
                return
            }
        }

        // A band already connected to the phone (e.g. by the WHOOP app) stops advertising, and it
        // may expose a service ID this library doesn't know. List everything the phone is connected
        // to and take a "WHOOP…" device that isn't the battery pack.
        let generic = [WhoopBleConstants.deviceInformationServiceUUID, WhoopBleConstants.batteryServiceUUID]
        for peripheral in manager.retrieveConnectedPeripherals(withServices: generic) {
            let name = peripheral.name ?? ""
            let isPack = name.uppercased().hasPrefix("WBB") || name.localizedCaseInsensitiveContains("powerpack")
            NSLog("[scan] phone-connected %@ name=%@ -> %@", peripheral.identifier.uuidString, name,
                  isPack ? "skip (battery pack)" : (name.uppercased().hasPrefix("WHOOP") ? "band" : "other"))
            if !isPack, name.uppercased().hasPrefix("WHOOP") {
                finishFindSelection(peripheralId: peripheral.identifier, name: peripheral.name, source: .systemConnected)
                return
            }
        }

        NSLog("[WhoopBLE] performFind: no connected peripheral found, scanning for 12s")
        setState(.scanning)
        // Unfiltered: WHOOP 5.0 bands may advertise only their name, so filtering by service UUID
        // finds nothing. The delegate keeps only WHOOP bands.
        manager.scanForPeripherals(withServices: nil, options: nil)

        scheduleFindTimeout(seconds: 12) { [weak self] in
            guard let self else { return }
            let scan = WhoopBleScanDiagnostics()
            guard self.state == .scanning else {
                self.finishFind(reason: "cancelled", scan: scan)
                return
            }
            let bluetoothAvailable = manager.state == .poweredOn
            if bluetoothAvailable {
                NSLog("[WhoopBLE] performFind: scan timed out, no WHOOP found")
                manager.stopScan()
            }
            self.setState(.idle)
            self.finishFind(reason: bluetoothAvailable ? "scan_timeout" : "bluetooth_unavailable", scan: scan)
        }
    }

    func scheduleFindTimeout(seconds: TimeInterval, action: @escaping () -> Void) {
        findTimeout?.cancel()
        let timeout = DispatchWorkItem(block: action)
        findTimeout = timeout
        bleQueue.asyncAfter(deadline: .now() + seconds, execute: timeout)
    }

    func finishFindSelection(
        peripheralId: UUID, name: String?, source: WhoopBleFindSource, scan: WhoopBleScanDiagnostics? = nil
    ) {
        connectionDiagnostics.lastFindResult = (peripheralId, source)
        finishFind(
            reason: source.rawValue, scan: scan, peripheralId: peripheralId,
            result: ["id": peripheralId.uuidString, "name": name]
        )
    }

    func finishFind(
        reason: String, scan: WhoopBleScanDiagnostics? = nil, peripheralId: UUID? = nil, result: [String: Any?]? = nil
    ) {
        guard !findCompletions.isEmpty else { return }
        let completions = findCompletions
        findCompletions.removeAll()
        findTimeout?.cancel()
        findTimeout = nil
        connectionDiagnostics.record(
            event: "find_finished", connectionState: state.rawValue, centralState: bluetoothState,
            reconnectIntent: autoReconnect, peripheralId: peripheralId?.uuidString, reason: reason, scan: scan
        )
        for completion in completions { completion(result) }
    }
}
