import Foundation
import CoreBluetooth
import CoreLocation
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

/// Developer only: a second OUI that pretends to belong to a friend, so two boards can be tried on one phone.
/// It gets its own owner token, a name and a personality; the app shows it on Friends and moves it with the signal.
struct DevFriend: Codable, Equatable {
    var id = UUID()
    var name = "Sam"
    var token: Data = Data((0..<8).map { _ in UInt8.random(in: 1...255) })
    /// Creativity, Extroversion, Adventure, Drive, Depth (Catalog.axes order), 0 to 1.
    var axes: [Double] = [0.7, 0.5, 0.6, 0.3, 0.5]
    var deviceName: String?

    var tokenHex: String { token.map { String(format: "%02x", $0) }.joined() }

    /// The person behind the test OUI, built from the personality sliders.
    var soul: Soul {
        var s = Soul(name: name)
        s.id = id
        var ax: [String: Double] = [:]
        for (i, a) in Catalog.axes.enumerated() where i < axes.count { ax[a.element.rawValue] = max(Catalog.axisMin, axes[i]) }
        s.axes = ax
        // two interests from each of their strongest sides, so cards have something to share
        let order = axes.indices.sorted { axes[$0] > axes[$1] }
        for (rank, i) in order.prefix(3).enumerated() where i < Catalog.axes.count {
            let el = Catalog.axes[i].element
            for f in Catalog.axisInterests.filter({ $0.element == el }).prefix(2) { s.setInterest(f.id, Double(16 - rank * 4)) }
        }
        var b = Basics(); b.age = 27; b.location = "Toronto"; b.status = .working
        s.basics = b
        return s
    }

    static var saved: DevFriend? {
        get { UserDefaults.standard.data(forKey: "dev.friend").flatMap { try? JSONDecoder().decode(DevFriend.self, from: $0) } }
        set {
            if let v = newValue, let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: "dev.friend") }
            else { UserDefaults.standard.removeObject(forKey: "dev.friend") }
        }
    }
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

    // MARK: Developer: the test friend's OUI
    enum DevPhase: Equatable { case idle, working(UUID), done, failed(String) }
    var devFriend: DevFriend? = DevFriend.saved { didSet { DevFriend.saved = devFriend } }
    var devPhase: DevPhase = .idle
    /// How strongly your OUI hears the test friend's (dBm), and when it last did.
    var devRSSI: Int?
    var devSeen: Date?
    /// Called when the test friend's signal changes (Friends moves their orb).
    @ObservationIgnored var onDevSignal: (() -> Void)?
    /// Called when the test friend's name or personality changes.
    @ObservationIgnored var onDevEdited: (() -> Void)?
    @ObservationIgnored private var devPeripheral: CBPeripheral?
    @ObservationIgnored private var devChars: [CBUUID: CBCharacteristic] = [:]
    @ObservationIgnored private var devStep = 0
    @ObservationIgnored private var devTarget: DevFriend?

    // MARK: Finder (Home): how far the test friend is, and which way
    /// What the finder knows right now.
    struct Finder: Equatable {
        var feet: Double?        // rough distance from the phone's own signal (falls back to your OUI's)
        var bearing: Double?     // compass degrees toward them, once you've turned enough to tell
        var heading: Double?     // where the phone points right now, compass degrees
        var live = false         // heard in the last 8 seconds
    }
    var finder = Finder()
    @ObservationIgnored private var finding = false
    @ObservationIgnored private var phoneSamples: [(t: Date, rssi: Int)] = []
    /// 24 slices of the compass (15 degrees each): the strongest signal heard while facing each way.
    @ObservationIgnored private var slices = [(rssi: Double, t: Date)?](repeating: nil, count: 24)
    @ObservationIgnored private lazy var compass: CLLocationManager = {
        let m = CLLocationManager()
        m.delegate = self
        m.headingFilter = 2
        return m
    }()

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
        if finding { scanForFinder() } else { central?.stopScan() }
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

    /// Home is open: listen for the test friend's OUI straight from the phone and follow the compass.
    func setFinding(_ on: Bool) {
        guard on != finding else { return }
        finding = on
        if on {
            start()
            if central?.state == .poweredOn { scanForFinder() }
            if CLLocationManager.headingAvailable() { compass.startUpdatingHeading() }
        } else {
            compass.stopUpdatingHeading()
            if !wantSearch { central?.stopScan() }
        }
    }
    private func scanForFinder() {
        central?.scanForPeripherals(withServices: [OUIBLE.service], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }
    /// One reading of the test friend's signal at the phone.
    private func phoneHeard(_ rssi: Int) {
        let now = Date()
        phoneSamples.append((now, rssi))
        phoneSamples.removeAll { now.timeIntervalSince($0.t) > 4 }
        if let h = finder.heading {
            // your body blocks the signal behind you: the slice you face when it's strongest points at them
            let i = Int(((h + 7.5).truncatingRemainder(dividingBy: 360)) / 15) % 24
            let old = slices[i].flatMap { now.timeIntervalSince($0.t) < 25 ? $0.rssi : nil }
            slices[i] = ((old.map { $0 * 0.6 + Double(rssi) * 0.4 } ?? Double(rssi)), now)
        }
        refreshFinder()
    }
    private func refreshFinder() {
        let now = Date()
        // distance: the median of the last few readings, through a simple path-loss curve
        // (about -52 dBm at 3 feet for an ESP32 at full power, falling off a little faster than open air)
        let recent = phoneSamples.map(\.rssi).sorted()
        var rssi: Double? = recent.isEmpty ? nil : Double(recent[recent.count / 2])
        if rssi == nil, let r = devRSSI, let s = devSeen, now.timeIntervalSince(s) < 8 { rssi = Double(r) }
        finder.feet = rssi.map { 3.28 * pow(10, (-52 - $0) / 22) }
        finder.live = rssi != nil
        // direction: needs readings from at least a third of the circle, and a clear winner
        let fresh = slices.enumerated().compactMap { i, v in v.flatMap { now.timeIntervalSince($0.t) < 25 ? (i, $0.rssi) : nil } }
        if fresh.count >= 8, let best = fresh.max(by: { $0.1 < $1.1 }) {
            let mean = fresh.map(\.1).reduce(0, +) / Double(fresh.count)
            finder.bearing = best.1 - mean >= 4 ? Double(best.0) * 15 : nil
        } else {
            finder.bearing = nil
        }
    }

    /// Turn a second OUI into the test friend's: claim it, then hand it to the friend's token.
    func provisionDevFriend(_ id: UUID, as friend: DevFriend) {
        guard let c = central, let p = discovered[id] else { return }
        c.stopScan()
        devTarget = friend
        devStep = 0
        devChars = [:]
        devPeripheral = p
        p.delegate = self
        devPhase = .working(id)
        c.connect(p)
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.devPhase == .working(id) else { return }
            self.devFail("Couldn't reach that OUI. Bring it closer and try again.")
        }
    }
    func removeDevFriend() {
        devFriend = nil; devRSSI = nil; devSeen = nil; devPhase = .idle
        onDevSignal?()
    }
    private func devFail(_ m: String) {
        if let p = devPeripheral { central?.cancelPeripheralConnection(p) }
        devPeripheral = nil
        devPhase = .failed(m)
    }
    private func devFinish() {
        guard var f = devTarget else { return }
        f.deviceName = found.first { $0.id == devPeripheral?.identifier }?.name ?? devPeripheral?.name ?? "OUI"
        devFriend = f
        onDevEdited?()
        if let p = devPeripheral { central?.cancelPeripheralConnection(p) }
        devPeripheral = nil
        devPhase = .done
        Resonator.shared.play(.snap)
        onDevSignal?()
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
        if let f = devFriend, f.tokenHex == id {
            devRSSI = devRSSI.map { ($0 * 2 + rssi) / 3 } ?? rssi
            devSeen = now
            if finding { refreshFinder() }
            onDevSignal?()
            return
        }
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
            if wantSearch { scan() } else if finding { scanForFinder() }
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
        if finding, let f = devFriend, let m = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
           m.count >= 13, m.subdata(in: m.startIndex + 5 ..< m.startIndex + 13) == f.token {
            phoneHeard(rssi)
        }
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
        if p === devPeripheral { p.discoverServices([OUIBLE.service]); return }
        discover(p)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        if p === devPeripheral { devFail("Couldn't reach that OUI. Bring it closer and try again."); return }
        if pairing { fail("Couldn't reach that OUI. Bring it closer and try again.") }
        else if p.identifier == pairedID { c.connect(p) }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        if p === devPeripheral { if case .working = devPhase { devFail("Lost the connection. Try again.") }; return }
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
        if p === devPeripheral {
            guard let s = p.services?.first(where: { $0.uuid == OUIBLE.service }) else { devFail("That doesn't look like an OUI."); return }
            p.discoverCharacteristics(nil, for: s); return
        }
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
                     ? "Your OUI didn't answer properly. Unplug it, plug it back in and try again."
                     : "Lost the connection. Bring your OUI closer and try again.")
            }
            return
        }
        p.discoverCharacteristics(nil, for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        if p === devPeripheral {
            for c in s.characteristics ?? [] { devChars[c.uuid] = c }
            // step 0: claim it as yours (works if it's free or already yours)
            guard let o = devChars[OUIBLE.owner] else { devFail("That OUI needs new firmware."); return }
            p.writeValue(token, for: o, type: .withResponse); return
        }
        for c in s.characteristics ?? [] { chars[c.uuid] = c }
        guard let owner = chars[OUIBLE.owner] else { if pairing { fail("That OUI needs new firmware.") }; return }
        // say who we are; the OUI either takes us as its owner, recognises us, or refuses
        p.writeValue(token, for: owner, type: .withResponse)
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        if p === devPeripheral {
            if error != nil { devFail("Setting it up didn't go through. Try again."); return }
            if let i = devChars[OUIBLE.info] { p.readValue(for: i) }
            return
        }
        guard c.uuid == OUIBLE.owner, !forgetting else { return }
        if error != nil { if pairing { fail("Pairing didn't go through. Try again.") }; return }
        if let info = chars[OUIBLE.info] { p.readValue(for: info) }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let d = c.value else { return }
        if p === devPeripheral {
            guard c.uuid == OUIBLE.info, let f = devTarget, let o = devChars[OUIBLE.owner] else { return }
            let state = d.count >= 2 ? d[d.startIndex + 1] : 0
            switch (devStep, state) {
            case (0, 1): devStep = 1; p.writeValue(f.token, for: o, type: .withResponse)   // ours now: hand it to the friend
            case (0, _): devStep = 2; p.writeValue(f.token, for: o, type: .withResponse)   // maybe it's already the friend's
            case (_, 1): devFinish()
            default: devFail("That OUI belongs to someone else. Hold its BOOT button for 3 seconds, then try again.")
            }
            return
        }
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

extension OUILink: CLLocationManagerDelegate {
    func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        guard h.headingAccuracy >= 0 else { return }
        finder.heading = h.magneticHeading
    }
    func locationManagerShouldDisplayHeadingCalibration(_ m: CLLocationManager) -> Bool { true }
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
