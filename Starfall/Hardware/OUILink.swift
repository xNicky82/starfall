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
    static let friends   = CBUUID(string: "53544641-4C4C-0000-0000-000000000008")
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

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var discovered: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var chars: [CBUUID: CBCharacteristic] = [:]
    @ObservationIgnored private var wantSearch = false
    @ObservationIgnored private var pairing = false
    @ObservationIgnored private var forgetting = false
    @ObservationIgnored private var widened = false
    /// The phone listens for OUI adverts itself, so a board is heard even when your own OUI isn't (or you don't have one).
    @ObservationIgnored private var listening = false
    @ObservationIgnored private var heardRSSI: [String: Double] = [:]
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
    func wake() { if isPaired { start() }; listen(true) }

    /// Listen for OUIs with the phone's own radio (foreground). Pairing and handing a board over pause it.
    func listen(_ on: Bool) {
        listening = on
        if on { start(); listenScan() } else if !wantSearch, devPeripheral == nil, !pairing { central?.stopScan() }
    }
    private func listenScan() {
        guard listening, !wantSearch, !pairing, devPeripheral == nil, let c = central, c.state == .poweredOn else { return }
        c.scanForPeripherals(withServices: [OUIBLE.service], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func startSearch() {
        wantSearch = true
        found = []
        start()
        if central?.state == .poweredOn { scan() }
    }
    func stopSearch() {
        wantSearch = false
        central?.stopScan()
        listenScan()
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
        listenScan()
    }
    private func devFinish() {
        guard var f = devTarget else { return }
        f.deviceName = found.first { $0.id == devPeripheral?.identifier }?.name ?? devPeripheral?.name ?? "OUI"
        devFriend = f
        onDevEdited?()
        if let p = devPeripheral { central?.cancelPeripheralConnection(p) }
        devPeripheral = nil
        devPhase = .done
        listenScan()
        Task { @MainActor in Social.shared.sendFriendsToOUI() } // your board treats the test friend's board as a friend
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
        listenScan()
    }

    private func finishForget() {
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        chars = [:]
        pairedID = nil
        pairedName = nil
        connected = false
        nearby = []
        Social.shared.ouiPaired(nil)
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
        listenScan()
        for u in [OUIBLE.encounter, OUIBLE.gesture] { if let c = chars[u] { p.setNotifyValue(true, for: c) } }
        Social.shared.ouiPaired(token) // other OUI owners can now find you by your OUI
        writeFriends()                 // and your board learns which boards are friends'
        if first {
            Resonator.shared.play(.snap)
            send(.mend)
        }
    }

    // MARK: Friends' boards and how far they are

    /// Friends' OUI tokens (hex), sent to the board so it can greet them and track them closely.
    private var friendTokens: [String] = []
    /// Distance to each OUI the board hears, in metres, from its signal and its calibrated power at 1 m.
    private var ranges: [String: (meters: Double, at: Date)] = [:]

    func setFriends(_ tokens: [String]) {
        let t = Array(Set(tokens.map { $0.lowercased() }.filter { $0.count == 16 })).sorted().prefix(16)
        guard Array(t) != friendTokens else { return }
        friendTokens = Array(t)
        writeFriends()
    }
    private func writeFriends() {
        guard let p = peripheral, connected, let c = chars[OUIBLE.friends] else { return } // older firmware: nothing to do
        var d = Data([UInt8(friendTokens.count)])
        for t in friendTokens { d.append(contentsOf: stride(from: 0, to: 16, by: 2).compactMap { UInt8(t.dropFirst($0).prefix(2), radix: 16) }) }
        p.writeValue(d, for: c, type: .withResponse)
    }
    /// How far away the OUI with this token is, if the board heard it in the last 8 seconds.
    func range(_ token: String) -> (meters: Double, at: Date)? {
        guard let r = ranges[token.lowercased()], Date().timeIntervalSince(r.at) < 8 else { return nil }
        return r
    }
    /// Direction from the signal alone, for a board with no GPS behind it (the test friend): your body blocks a
    /// Bluetooth signal, so it reads strongest when you face it. As you turn, each heading's signal is remembered,
    /// and the strongest arc is where they are. Twenty four slices of 15 degrees, forgotten after 30 seconds.
    private var sweeps: [String: [(rssi: Double, at: Date)?]] = [:]
    private func sweep(_ id: String, rssi: Int) {
        guard let h = Compass.shared.heading else { return }
        var bins = sweeps[id] ?? Array(repeating: nil, count: 24)
        let i = Int(h / 15) % 24
        let old = bins[i].flatMap { Date().timeIntervalSince($0.at) < 30 ? $0.rssi : nil }
        bins[i] = ((old.map { $0 * 0.6 + Double(rssi) * 0.4 }) ?? Double(rssi), Date())
        sweeps[id] = bins
    }
    /// Best guess at the direction of the board with this token (degrees from north), and how sure it is (0..1).
    func bearing(_ token: String) -> (deg: Double, sure: Double)? {
        guard let bins = sweeps[token.lowercased()] else { return nil }
        let now = Date()
        let live = bins.enumerated().compactMap { i, b in b.flatMap { now.timeIntervalSince($0.at) < 30 ? (i, $0.rssi) : nil } }
        guard let top = live.max(by: { $0.1 < $1.1 }) else { return nil }
        // circular mean of the slices within 4 dB of the strongest
        var x = 0.0, y = 0.0
        for (i, r) in live where r > top.1 - 4 {
            let a = (Double(i) * 15 + 7.5) * .pi / 180, w = pow(10, (r - top.1) / 10)
            x += cos(a) * w; y += sin(a) * w
        }
        let deg = (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        let low = live.map(\.1).min() ?? top.1
        return (deg, min(1, Double(live.count) / 12) * min(1, (top.1 - low) / 6))
    }

    /// Signal strength isn't distance: a wall or a body knocks 10 to 20 dB off, which reads as tens of metres.
    /// People walk at about 1.5 m/s, so the estimate may only grow that fast; a sudden drop in signal is treated
    /// as something in the way, not as someone vanishing down the street. Getting closer is believed quickly.
    private func steady(_ id: String, raw: Double, now: Date) -> Double {
        let raw = min(raw, 40)
        guard let last = ranges[id], now.timeIntervalSince(last.at) < 20 else { return raw }
        let dt = max(0.05, now.timeIntervalSince(last.at))
        let up = 1.6 * dt + 0.15
        if raw > last.meters { return min(raw, last.meters + up) }
        return last.meters + (raw - last.meters) * 0.5
    }

    /// Log-distance path loss: indoors and out, a body or two in the way. Good to a metre or two up close.
    static func meters(rssi: Int, txAt1m: Int) -> Double { pow(10, Double(txAt1m - rssi) / (10 * 2.2)) }

    private func heard(_ d: Data) {
        guard d.count >= 9 else { return }
        let id = d.prefix(8).map { String(format: "%02x", $0) }.joined()
        let rssi = Int(Int8(bitPattern: d[d.startIndex + 8]))
        // firmware 2 adds the other board's calibrated power at 1 m; older boards are close to -59
        let tx = d.count >= 10 ? Int(Int8(bitPattern: d[d.startIndex + 9])) : -59
        let now = Date()
        ranges[id] = (steady(id, raw: OUILink.meters(rssi: rssi, txAt1m: tx == 0 ? -59 : tx), now: now), now)
        if friendTokens.contains(id) || devFriend?.tokenHex == id {
            sweep(id, rssi: rssi)
            Task { @MainActor in Social.shared.liveWhereabouts() }
        }
        if let f = devFriend, f.tokenHex == id {
            devRSSI = devRSSI.map { ($0 * 2 + rssi) / 3 } ?? rssi
            devSeen = now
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
            if wantSearch { scan() } else { listenScan() }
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
        // a paired board's scan response carries [FF FF 'O' 'U' v][8 byte owner token][i8 signal at 1 m]
        if let m = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, m.count >= 13 {
            let b = [UInt8](m)
            guard b[0] == 0xFF, b[1] == 0xFF, b[2] == 0x4F, b[3] == 0x55 else { return }
            let tok = Data(b[5..<13])
            guard tok != token, !tok.allSatisfy({ $0 == 0 }) else { return } // your own board, or one nobody owns
            let id = tok.map { String(format: "%02x", $0) }.joined()
            // the phone hears every advert, so smooth it before it turns into metres (Bluetooth jumps 5 to 10 dB)
            let est = heardRSSI[id].map { $0 * 0.7 + Double(rssi) * 0.3 } ?? Double(rssi)
            heardRSSI[id] = est
            var d = tok
            d.append(UInt8(bitPattern: Int8(clamping: Int(est.rounded()))))
            d.append(b.count >= 14 ? b[13] : 0)
            heard(d)
        }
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

/// Every meaningful cue the phone plays, the OUI plays too. Slider ticks stay on the phone.
final class OUIOutput: ResonanceOutput {
    let label = "OUI"
    var isAvailable: Bool { OUILink.shared.connected }
    func perform(_ score: VibrationScore) {
        guard score.name != "tick" else { return }
        DispatchQueue.main.async { OUILink.shared.send(score) }
    }
}
