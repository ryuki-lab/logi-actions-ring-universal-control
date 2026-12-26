import AppKit
import CoreGraphics
import Darwin
import Foundation
import IOKit.hid

// MXRingTrigger runs on the Mac WITH the Logi Bolt receiver attached. While Universal
// Control has moved the pointer to the other Mac, it forwards thumb button presses.

struct TriggerConfig: Codable {
    var peerHost = ""  // empty = discover with Bonjour
    var peerPort: UInt16 = 49152
    var probeTimeoutMs = 60

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        peerHost = try c.decodeIfPresent(String.self, forKey: .peerHost) ?? peerHost
        peerPort = try c.decodeIfPresent(UInt16.self, forKey: .peerPort) ?? peerPort
        probeTimeoutMs = min(max(try c.decodeIfPresent(Int.self, forKey: .probeTimeoutMs) ?? probeTimeoutMs, 10), 500)
    }
}

func log(_ msg: String) { appendLog(msg, to: "trigger.log") }

func loadConfig() -> TriggerConfig {
    guard let data = try? Data(contentsOf: dataDir().appendingPathComponent("trigger.json")) else { return TriggerConfig() }
    do { return try JSONDecoder().decode(TriggerConfig.self, from: data) } catch {
        log("trigger.json is invalid, using defaults")
        return TriggerConfig()
    }
}

struct Peer: Equatable { let host: String; let port: UInt16 }
struct RemoteStatus { let accessibility: Bool; let edgePinned: Bool; let idleMs: Double }

// MARK: - Authenticated UDP client

func request(_ cmd: String, to peer: Peer, secret: Data, timeoutMs: Int) -> [String: Any]? {
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = peer.port.bigEndian
    guard inet_pton(AF_INET, peer.host, &addr.sin_addr) == 1 else { return nil }
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var tv = timeval(tv_sec: timeoutMs / 1000, tv_usec: Int32((timeoutMs % 1000) * 1000))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    let ts = Int64(Date().timeIntervalSince1970 * 1000)
    let nonce = UUID().uuidString
    let sig = hmacHex(secret: secret, message: requestMessage(cmd: cmd, ts: ts, nonce: nonce))
    guard let data = try? JSONSerialization.data(withJSONObject: ["cmd": cmd, "ts": ts, "nonce": nonce, "sig": sig] as [String: Any]) else { return nil }
    let sent = data.withUnsafeBytes { raw in
        withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, raw.baseAddress, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }
    guard sent == data.count else { return nil }
    var buf = [UInt8](repeating: 0, count: 2048)
    let n = recv(fd, &buf, buf.count, 0)
    guard n > 0,
          let reply = try? JSONSerialization.jsonObject(with: Data(buf.prefix(n))) as? [String: Any],
          let body = reply["body"] as? String, let replySig = reply["sig"] as? String,
          isValidHmac(secret: secret, message: responseMessage(cmd: cmd, nonce: nonce, body: body), hex: replySig) else { return nil }
    return try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
}

func remoteStatus(_ peer: Peer, secret: Data, timeoutMs: Int) -> RemoteStatus? {
    guard let r = request("STATUS", to: peer, secret: secret, timeoutMs: timeoutMs), r["ok"] as? Bool == true else { return nil }
    return RemoteStatus(accessibility: r["accessibility"] as? Bool ?? false,
                        edgePinned: r["edgePinned"] as? Bool ?? false,
                        idleMs: r["idleMs"] as? Double ?? 999_999)
}

// MARK: - Bonjour discovery

final class PeerBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private(set) var peer: Peer?

    func start() {
        browser.delegate = self
        browser.searchForServices(ofType: "_mxcrossmac._udp.", inDomain: "local.")
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let secret = loadSecret(), let port = UInt16(exactly: sender.port) else { return }
        for data in sender.addresses ?? [] where data.count >= MemoryLayout<sockaddr_in>.size {
            let host: String? = data.withUnsafeBytes { raw in
                var sin = raw.loadUnaligned(as: sockaddr_in.self)
                guard sin.sin_family == sa_family_t(AF_INET) else { return nil }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                return inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)).map { String(cString: $0) }
            }
            // Anyone on the network can advertise, so only trust a peer that knows the secret.
            guard let host, remoteStatus(Peer(host: host, port: port), secret: secret, timeoutMs: 300) != nil else { continue }
            peer = Peer(host: host, port: port)
            log("receiver discovered")
            return
        }
    }
}

// MARK: - Routing

func pointerIsOnRemote(localEdge: Bool, localIdleMs: Double, remote: RemoteStatus) -> Bool {
    guard localEdge else { return false }
    return !remote.edgePinned || remote.idleMs + 20 < localIdleMs
}

final class Controller {
    let browser = PeerBrowser()

    var peer: Peer? {
        let cfg = loadConfig()
        if !cfg.peerHost.isEmpty { return Peer(host: cfg.peerHost, port: cfg.peerPort) }
        return browser.peer
    }

    /// nil when the receiver did not answer.
    func remoteState() -> (onRemote: Bool, status: RemoteStatus)? {
        guard let peer, let secret = loadSecret(),
              let st = remoteStatus(peer, secret: secret, timeoutMs: loadConfig().probeTimeoutMs) else { return nil }
        return (pointerIsOnRemote(localEdge: localCursorIsAtOuterEdge(margin: 3), localIdleMs: localMouseIdleMs(), remote: st), st)
    }

    func forwardPress() {
        guard let state = remoteState() else { log("press ignored: receiver did not answer"); return }
        guard state.onRemote else { return }
        log(openRemoteRing() ? "ring opened on receiver" : "receiver could not open the ring")
    }

    func openRemoteRing() -> Bool {
        guard let peer, let secret = loadSecret() else { return false }
        return request("TRIGGER_RING", to: peer, secret: secret, timeoutMs: 200)?["ok"] as? Bool == true
    }
}

// MARK: - HID++ thumb button

/// True when a HID++ 2.0 "diverted buttons" report lists the MX Master 4 thumb button (control 0x01A0).
func reportContainsThumbButton(_ r: [UInt8]) -> Bool {
    r.count >= 12 && stride(from: 4, to: 12, by: 2).contains { r[$0] == 0x01 && r[$0 + 1] == 0xA0 }
}

/// Logi Options+ stops diverting the thumb button once Universal Control takes the pointer away,
/// so the press never reaches this Mac. While the pointer is remote, divert it again (temporary
/// flag only) and forward presses. Logi Options+ restores its own settings when the pointer returns.
final class ThumbButtonWatcher {
    private let controller: Controller
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var timer: Timer?
    private var index: UInt8 = 0      // device slot on the receiver
    private var feature: UInt8 = 0    // slot of HID++ feature 0x1B04
    private var candidates: [UInt8: UInt8] = [:]
    private var lastProbe = 0.0, lastCheck = 0.0, remoteSince = 0.0
    private var onRemote = false, pressed = false
    private let swId: UInt8 = 0x0A

    init(controller: Controller) { self.controller = controller }

    func start() {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = m
        // Vendor channel of the Logi Bolt receiver only: no pointer movement, no keyboards.
        IOHIDManagerSetDeviceMatching(m, ["VendorID": 0x046D, "ProductID": 0xC548, "PrimaryUsagePage": 0xFF00] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, { ctx, _, _, dev in
            let me = Unmanaged<ThumbButtonWatcher>.fromOpaque(ctx!).takeUnretainedValue()
            me.reset(dev)
            log("Bolt receiver attached")
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { ctx, _, _, _ in
            Unmanaged<ThumbButtonWatcher>.fromOpaque(ctx!).takeUnretainedValue().reset(nil)
            log("Bolt receiver removed")
        }, ctx)
        IOHIDManagerRegisterInputReportCallback(m, { ctx, _, _, _, _, p, n in
            Unmanaged<ThumbButtonWatcher>.fromOpaque(ctx!).takeUnretainedValue()
                .handle(Array(UnsafeBufferPointer(start: p, count: n)))
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let res = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        if res != 0 { log(String(format: "could not open HID (%08x)", res)) }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func reset(_ dev: IOHIDDevice?) {
        device = dev
        index = 0
        candidates = [:]
        lastProbe = 0
        onRemote = false
        pressed = false
    }

    private func send(_ bytes: [UInt8]) {
        guard let device else { return }
        let report = bytes + [UInt8](repeating: 0, count: 20 - bytes.count)
        IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0x11, report, report.count)
    }

    private func readReporting(_ i: UInt8, _ f: UInt8) { send([0x11, i, f, 0x20 | swId, 0x01, 0xA0]) }

    private func handle(_ r: [UInt8]) {
        guard r.count >= 7, r[0] == 0x11 else { return }
        if index == 0, r[2] == 0x00, r[3] == swId, r[4] != 0 {  // slot of feature 0x1B04
            candidates[r[1]] = r[4]
            readReporting(r[1], r[4])
        } else if r[3] == (0x20 | swId), r[4] == 0x01, r[5] == 0xA0 {  // current thumb button reporting
            if index == 0, candidates[r[1]] == r[2] {
                index = r[1]
                feature = r[2]
                log("MX Master 4 found")
            }
            if onRemote, r[1] == index, r[2] == feature, r[6] & 0x01 == 0 {
                send([0x11, index, feature, 0x30 | swId, 0x01, 0xA0, 0x03])  // divert, not persistent
            }
        } else if index != 0, r[1] == index, r[2] == feature, r[3] == 0x00 {  // diverted buttons
            let now = reportContainsThumbButton(r)
            defer { pressed = now }
            // With the pointer on this Mac, Logi Options+ opens the ring itself.
            if now, !pressed, localCursorIsAtOuterEdge(margin: 3) {
                DispatchQueue.main.async { [controller] in controller.forwardPress() }
            }
        }
    }

    private func tick() {
        guard device != nil else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if index == 0 {
            if now - lastProbe > 5 {
                lastProbe = now
                for i in UInt8(1)...6 { send([0x11, i, 0x00, swId, 0x1B, 0x04]) }
            }
            return
        }
        guard localCursorIsAtOuterEdge(margin: 3) else { onRemote = false; return }
        // Check often right after the switch, then rarely.
        guard now - lastCheck >= ((!onRemote || now - remoteSince < 3) ? 0.5 : 5) else { return }
        lastCheck = now
        guard let state = controller.remoteState() else { return }
        if state.onRemote && !onRemote { remoteSince = now }
        onRemote = state.onRemote
        // Do not keep the mouse awake while nobody is using it.
        if onRemote && (state.status.idleMs < 6000 || now - remoteSince < 3) { readReporting(index, feature) }
    }
}

final class TriggerDelegate: NSObject, NSApplicationDelegate {
    private let controller = Controller()
    private lazy var watcher = ThumbButtonWatcher(controller: controller)

    func applicationDidFinishLaunching(_ notification: Notification) {
        if loadSecret() == nil { log("secret.key is missing or too short") }
        controller.browser.start()
        watcher.start()
        log("started")
    }
}

func runTests() {
    let one = [CGRect(x: 0, y: 0, width: 1000, height: 800)]
    precondition(isPointAtOuterEdge(loc: CGPoint(x: 999.9, y: 400), frames: one))
    precondition(!isPointAtOuterEdge(loc: CGPoint(x: 500, y: 400), frames: one))
    let two = one + [CGRect(x: 1000, y: 0, width: 1000, height: 800)]
    precondition(!isPointAtOuterEdge(loc: CGPoint(x: 999.9, y: 400), frames: two))  // shared edge

    func st(_ edge: Bool, _ idle: Double) -> RemoteStatus { RemoteStatus(accessibility: true, edgePinned: edge, idleMs: idle) }
    precondition(pointerIsOnRemote(localEdge: true, localIdleMs: 5000, remote: st(false, 50)))
    precondition(pointerIsOnRemote(localEdge: true, localIdleMs: 5000, remote: st(true, 20)))
    precondition(!pointerIsOnRemote(localEdge: true, localIdleMs: 20, remote: st(true, 5000)))
    precondition(!pointerIsOnRemote(localEdge: false, localIdleMs: 5000, remote: st(false, 50)))

    let secret = Data("dummy-secret-for-tests-only".utf8)
    let sig = hmacHex(secret: secret, message: "m")
    precondition(isValidHmac(secret: secret, message: "m", hex: sig))
    precondition(!isValidHmac(secret: secret, message: "n", hex: sig))
    precondition(!isValidHmac(secret: secret, message: "m", hex: "zz"))
    precondition(!isValidHmac(secret: secret, message: "m", hex: String(repeating: "é", count: 32)))

    precondition(reportContainsThumbButton([0x11, 2, 13, 0, 0x01, 0xA0, 0, 0, 0, 0, 0, 0]))
    precondition(reportContainsThumbButton([0x11, 2, 13, 0, 0x00, 0x53, 0x01, 0xA0, 0, 0, 0, 0]))
    precondition(!reportContainsThumbButton([0x11, 2, 13, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
    print("PASS: MXRingTrigger logic")
}

let args = CommandLine.arguments
if args.contains("--test-logic") { runTests(); exit(0) }
if args.contains("--status") || args.contains("--open-ring") {
    let controller = Controller()
    if controller.peer == nil {
        controller.browser.start()
        let deadline = Date().addingTimeInterval(5)
        while controller.peer == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    }
    if args.contains("--open-ring") {
        let ok = controller.openRemoteRing()
        print(ok ? "Shortcut sent on the receiver" : "FAILED: no receiver, or Accessibility is off there")
        exit(ok ? 0 : 1)
    }
    guard let peer = controller.peer, let secret = loadSecret(),
          let st = remoteStatus(peer, secret: secret, timeoutMs: 300) else {
        print("Receiver: NO RESPONSE")
        exit(1)
    }
    print("Receiver: ONLINE\nAccessibility on receiver: \(st.accessibility ? "on" : "OFF")")
    exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = TriggerDelegate()
app.delegate = delegate
app.run()
