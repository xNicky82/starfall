import Foundation
import CoreBluetooth
import Observation

/// Bluetooth UUIDs shared with the OUI firmware (firmware/oui/src/main.cpp).
enum OUIBLE {
    static let service   = CBUUID(string: "53544641-4C4C-0000-0000-000000000001")
    static let score     = CBUUID(string: "53544641-4C4C-0000-0000-000000000002")
    static let owner     = CBUUID(string: "53544641-4C4C-0000-0000-000000000004")
    static let gesture   = CBUUID(string: "53544641-4C4C-0000-0000-000000000005")
    static let encounter = CBUUID(string: "53544641-4C4C-0000-0000-000000000006")
    static let info      = CBUUID(string: "53544641-4C4C-0000-0000-000000000007")
}

/// Your OUI: finding it, pairing with it, staying connected, and hearing about other OUIs nearby.
/// Bluetooth only wakes up once you've paired or opened "Pair with OUI", so nobody gets a permission prompt for nothing.
@Observable
final class OUILink: NSObject {
    static let shared = OUILink()

    enum Phase: Equatable {
        case idle
        case unavailable(String)
        case searching
        case connecting(UUID)
        case paired
        case failed(String)
    }
    struct Found: Identifiable, Equatable { let id: UUID; var name: String; var rssi: Int }
    struct Nearby: Identifiable, Equatable { let id: String; var rssi: Int; var seen: Date }

    var phase: Phase = .idle
    var found: [Found] = []
    var nearby: [Nearby] = []
    var connected = false
    private(set) var pairedName: String? = UserDefaults.standard.string(forKey: "oui.name")
    var isPaired: Bool { pairedID != nil }
    /// OUIs heard in the last 30 seconds.
    var nearbyNow: [Nearby] { nearby.filter { Date().timeIntervalSince($0.seen) < 30 } }
    /// Something worth a toast ("Someone with an OUI is nearby").
    @ObservationIgnored var onEvent: ((String) -> Void)?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var discovered: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var chars: [CBUUID: CBCharacteristic] = [:]
    @ObservationIgnored private var wantSearch = false
    @ObservationIgnored private var pairing = false
    @ObservationIgnored private var forgetting = false
    @ObservationIgnored private var widened = false
    private var pairedID: UUID? = UserDefaults.standard.string(forKey: "oui.id").flatMap(UUID.init)

    /// Who you are to every OUI: 8 random bytes made once on this phone.
    let token: Data = {
        if let d = UserDefaults.standard.data(forKey: "oui.token"), d.count == 8 { return d }
        var b = [UInt8](repeating: 0, count: 8)
        for i in 0..<8 { b[i] = UInt8.random(in: 0...255) }
        if b.allSatisfy({ $0 == 0 }) { b[0] = 1 }
        let d = Data(b)
        UserDefaults.standard.set(d, forKey: "oui.token")
        return d
    }()

    private override init() {
        super.init()
        Resonator.shared.attach(OUIOutput())
    }

    // MARK: Public

    /// On launch: if you've paired before, reconnect quietly (iOS keeps the request open until it's in range).
    func wake() { if isPaired { start() } }

    func startSearch() {
        wantSearch = true
        found = []
        start()
        if central?.state == .poweredOn { scan() }
    }
    func stopSearch() {
        wantSearch = false
        central?.stopScan()
        if case .searching = phase { phase = isPaired ? .paired : .idle }
        if case .failed = phase { phase = isPaired ? .paired : .idle }
    }

    func pair(_ id: UUID) {
        guard let c = central, let p = discovered[id] else { return }
        c.stopScan()
        if let old = peripheral, old.identifier != id { c.cancelPeripheralConnection(old) }
        pairing = true
        peripheral = p
        p.delegate = self
        phase = .connecting(id)
        c.connect(p)
        // a stuck attempt shouldn't spin forever
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.pairing, self.phase == .connecting(id) else { return }
            self.fail("Couldn't reach that OUI. Bring it closer and try again.")
        }
        Resonator.shared.play(.tick)
    }

    func forget() {
        forgetting = true
        if let p = peripheral, let c = chars[OUIBLE.owner], connected {
            p.writeValue(Data(repeating: 0, count: 8), for: c, type: .withResponse)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.finishForget() }
        } else {
            finishForget()
        }
    }

    /// Play a vibration score on the OUI (its LED, and a motor once one is wired).
    func send(_ score: VibrationScore) {
        guard connected, let p = peripheral, let c = chars[OUIBLE.score] else { return }
        let type: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.writeValue(score.encoded(), for: c, type: type)
    }

    // MARK: Internals

    private func start() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main, options: [
                CBCentralManagerOptionRestoreIdentifierKey: "starfall.oui",
                CBCentralManagerOptionShowPowerAlertKey: false,
            ])
        }
    }

    private func scan() {
        guard let c = central, c.state == .poweredOn else { return }
        phase = .searching
        c.scanForPeripherals(withServices: [OUIBLE.service], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    private func reconnect() {
        guard let c = central, c.state == .poweredOn, let id = pairedID, !forgetting else { return }
        if let p = peripheral ?? c.retrievePeripherals(withIdentifiers: [id]).first {
            peripheral = p
            p.delegate = self
            if p.state == .connected { discover(p) } else { c.connect(p) }
        }
        if !wantSearch { phase = .paired }
    }

    private func discover(_ p: CBPeripheral) {
        chars = [:]
        widened = false
        p.discoverServices([OUIBLE.service])
    }

    private func fail(_ message: String) {
        pairing = false
        if let p = peripheral, p.identifier != pairedID { central?.cancelPeripheralConnection(p); peripheral = nil }
        phase = .failed(message)
    }

    private func finishForget() {
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        chars = [:]
        pairedID = nil
        pairedName = nil
        connected = false
        nearby = []
        UserDefaults.standard.removeObject(forKey: "oui.id")
        UserDefaults.standard.removeObject(forKey: "oui.name")
        forgetting = false
        phase = .idle
    }

    private func paired(_ p: CBPeripheral) {
        let first = pairing
        pairing = false
        pairedID = p.identifier
        let name = found.first(where: { $0.id == p.identifier })?.name ?? pairedName ?? p.name ?? "OUI"
        pairedName = name
        UserDefaults.standard.set(p.identifier.uuidString, forKey: "oui.id")
        UserDefaults.standard.set(name, forKey: "oui.name")
        connected = true
        wantSearch = false
        central?.stopScan()
        phase = .paired
        for u in [OUIBLE.encounter, OUIBLE.gesture] { if let c = chars[u] { p.setNotifyValue(true, for: c) } }
        if first {
            Resonator.shared.play(.snap)
            send(.mend)
        }
    }

    private func heard(_ d: Data) {
        guard d.count >= 9 else { return }
        let id = d.prefix(8).map { String(format: "%02x", $0) }.joined()
        let rssi = Int(Int8(bitPattern: d[d.startIndex + 8]))
        let now = Date()
        if let i = nearby.firstIndex(where: { $0.id == id }) {
            let away = now.timeIntervalSince(nearby[i].seen) > 60
            nearby[i].rssi = rssi; nearby[i].seen = now
            if away { arrived() }
        } else {
            nearby.append(Nearby(id: id, rssi: rssi, seen: now))
            arrived()
        }
        nearby.removeAll { now.timeIntervalSince($0.seen) > 600 }
    }
    private func arrived() {
        Resonator.shared.play(.pulse(0.7))
        onEvent?("Someone with an OUI is nearby")
    }
}

// MARK: - CBCentralManagerDelegate

extension OUILink: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            if case .unavailable = phase { phase = isPaired ? .paired : .idle }
            if isPaired { reconnect() }
            if wantSearch { scan() }
        case .poweredOff:
            connected = false
            phase = .unavailable("Turn on Bluetooth to find your OUI")
        case .unauthorized:
            phase = .unavailable("Starfall needs Bluetooth. Allow it in the Settings app.")
        case .unsupported:
            phase = .unavailable("Bluetooth isn't available on this device")
        default:
            break
        }
    }

    func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        if let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first {
            peripheral = p
            p.delegate = self
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let rssi = RSSI.intValue
        guard rssi < 0 else { return } // 127 means unknown
        discovered[p.identifier] = p
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? "OUI"
        if let i = found.firstIndex(where: { $0.id == p.identifier }) {
            found[i].rssi = (found[i].rssi * 3 + rssi) / 4
            if name.count > found[i].name.count { found[i].name = name } // "OUI-3FA2" beats the short "OUI"
        } else {
            found.append(Found(id: p.identifier, name: name, rssi: rssi))
        }
        found.sort { $0.rssi > $1.rssi }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.delegate = self
        discover(p)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        if pairing { fail("Couldn't reach that OUI. Bring it closer and try again.") }
        else if p.identifier == pairedID { c.connect(p) }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p.identifier == peripheral?.identifier else { return }
        connected = false
        chars = [:]
        if pairing { fail("Lost the connection. Try again.") }
        // keep a connection request open: iOS reconnects as soon as your OUI is back in range
        if p.identifier == pairedID && !forgetting { c.connect(p) }
    }
}

// MARK: - CBPeripheralDelegate

extension OUILink: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == OUIBLE.service }) else {
            // The filtered lookup can come back empty on a cached or half-ready link: ask for everything once.
            if !widened {
                widened = true
                p.discoverServices(nil)
                return
            }
            print("[oui] services on \(p.name ?? "?"): \(p.services?.map(\.uuid.uuidString) ?? []) error: \(String(describing: error))")
            if pairing {
                fail(error == nil
                     ? "Your iPhone remembers this board from before. Turn Bluetooth off and on in Control Center, then try again."
                     : "Lost the connection. Bring your OUI closer and try again.")
            }
            return
        }
        p.discoverCharacteristics(nil, for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for c in s.characteristics ?? [] { chars[c.uuid] = c }
        guard let owner = chars[OUIBLE.owner] else { if pairing { fail("That OUI needs new firmware.") }; return }
        // say who we are; the OUI either takes us as its owner, recognises us, or refuses
        p.writeValue(token, for: owner, type: .withResponse)
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard c.uuid == OUIBLE.owner, !forgetting else { return }
        if error != nil { if pairing { fail("Pairing didn't go through. Try again.") }; return }
        if let info = chars[OUIBLE.info] { p.readValue(for: info) }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let d = c.value else { return }
        switch c.uuid {
        case OUIBLE.info:
            let state = d.count >= 2 ? d[d.startIndex + 1] : 0
            if state == 1 {
                paired(p)
            } else if state == 2 {
                if pairing { fail("This OUI belongs to someone else. Hold its BOOT button for 3 seconds to reset it, then try again.") }
                else { connected = false }
            } else if pairing {
                fail("Pairing didn't go through. Try again.")
            }
        case OUIBLE.encounter:
            heard(d)
        case OUIBLE.gesture:
            Resonator.shared.play(.tick)
            onEvent?("Your OUI says hi")
        default:
            break
        }
    }
}

/// Every meaningful cue the phone plays, the OUI plays too. Slider ticks stay on the phone.
final class OUIOutput: ResonanceOutput {
    let label = "OUI"
    var isAvailable: Bool { OUILink.shared.connected }
    func perform(_ score: VibrationScore) {
        guard score.name != "tick" else { return }
        DispatchQueue.main.async { OUILink.shared.send(score) }
    }
}
