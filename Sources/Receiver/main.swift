import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

// MXRingReceiver runs on the Mac WITHOUT the mouse attached. When an authenticated
// request arrives it presses the keyboard shortcut that opens Actions Ring.

struct ReceiverConfig: Codable {
    var bindAddress = "0.0.0.0"
    var listenPort: UInt16 = 49152
    var advertise = true
    var shortcutKeyCode: UInt16 = 15  // kVK_ANSI_R
    var shortcutModifiers = ["control", "option", "shift"]
    var premiereSideButtons = false

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bindAddress = try c.decodeIfPresent(String.self, forKey: .bindAddress) ?? bindAddress
        listenPort = try c.decodeIfPresent(UInt16.self, forKey: .listenPort) ?? listenPort
        advertise = try c.decodeIfPresent(Bool.self, forKey: .advertise) ?? advertise
        shortcutKeyCode = try c.decodeIfPresent(UInt16.self, forKey: .shortcutKeyCode) ?? shortcutKeyCode
        shortcutModifiers = try c.decodeIfPresent([String].self, forKey: .shortcutModifiers) ?? shortcutModifiers
        premiereSideButtons = try c.decodeIfPresent(Bool.self, forKey: .premiereSideButtons) ?? premiereSideButtons
    }
}

func log(_ msg: String) { appendLog(msg, to: "receiver.log") }

func loadConfig() -> ReceiverConfig {
    let url = dataDir().appendingPathComponent("receiver.json")
    guard let data = try? Data(contentsOf: url) else { return ReceiverConfig() }
    do { return try JSONDecoder().decode(ReceiverConfig.self, from: data) } catch {
        log("receiver.json is invalid, using defaults")
        return ReceiverConfig()
    }
}

/// Only loopback, link-local and RFC 1918 senders are answered.
func isPrivateIPv4(_ addr: in_addr) -> Bool {
    let ip = UInt32(bigEndian: addr.s_addr)
    let a = ip >> 24, b = (ip >> 16) & 0xFF
    return a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b)) || (a == 169 && b == 254)
}

func eventFlags(_ names: [String]) -> CGEventFlags {
    var flags: CGEventFlags = []
    for n in names.map({ $0.lowercased() }) {
        switch n {
        case "control", "ctrl": flags.insert(.maskControl)
        case "option", "opt", "alt": flags.insert(.maskAlternate)
        case "shift": flags.insert(.maskShift)
        case "command", "cmd": flags.insert(.maskCommand)
        default: break
        }
    }
    return flags
}

func pressKey(_ keyCode: UInt16, _ flags: CGEventFlags) -> Bool {
    let src = CGEventSource(stateID: .hidSystemState)
    guard AXIsProcessTrusted(),
          let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
          let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else { return false }
    down.flags = flags
    up.flags = flags
    down.post(tap: .cghidEventTap)
    usleep(18_000)
    up.post(tap: .cghidEventTap)
    return true
}

// MARK: - Optional: Back/Forward -> Undo/Redo in Premiere Pro

final class PremiereButtonTap {
    private var tap: CFMachPort?

    func ensureStarted() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask = (1 << CGEventType.otherMouseDown.rawValue) | (1 << CGEventType.otherMouseUp.rawValue)
        guard let t = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, ctx in
                Unmanaged<PremiereButtonTap>.fromOpaque(ctx!).takeUnretainedValue().handle(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        tap = t
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        log("Premiere Pro side buttons enabled")
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        guard button == 3 || button == 4,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.contains("PremierePro") == true else {
            return Unmanaged.passUnretained(event)
        }
        if type == .otherMouseDown {
            _ = pressKey(6, button == 3 ? .maskCommand : [.maskCommand, .maskShift])  // Z
        }
        return nil
    }
}

// MARK: - UDP server

final class Server {
    private let config: ReceiverConfig
    private let secret: Data
    private var fd: Int32 = -1
    private var seenNonces: [String: Int64] = [:]

    init(config: ReceiverConfig, secret: Data) {
        self.config = config
        self.secret = secret
    }

    func start() -> Bool {
        fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return false }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = config.listenPort.bigEndian
        guard inet_pton(AF_INET, config.bindAddress, &addr.sin_addr) == 1 else { return false }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            log("bind to port \(config.listenPort) failed (errno \(errno))")
            return false
        }
        DispatchQueue(label: "mxcrossmac.udp", qos: .userInteractive).async { [self] in receiveLoop() }
        return true
    }

    private func receiveLoop() {
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            var src = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &src) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &len) }
            }
            if n < 0 && errno != EINTR { usleep(100_000) }
            guard n > 0, isPrivateIPv4(src.sin_addr), let reply = reply(to: Data(buf.prefix(n))) else { continue }
            _ = reply.withUnsafeBytes { raw in
                withUnsafePointer(to: &src) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, raw.baseAddress, reply.count, 0, $0, len) }
                }
            }
        }
    }

    /// Returns nil (silence) for anything unauthenticated, stale or replayed.
    private func reply(to data: Data) -> Data? {
        guard let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cmd = req["cmd"] as? String, let ts = req["ts"] as? Int64,
              let nonce = req["nonce"] as? String, nonce.count <= 64, let sig = req["sig"] as? String else { return nil }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        guard ts > now - 60_000, ts < now + 60_000, seenNonces[nonce] == nil,
              isValidHmac(secret: secret, message: requestMessage(cmd: cmd, ts: ts, nonce: nonce), hex: sig) else { return nil }
        // Keep nonces for longer than any accepted timestamp stays valid.
        if seenNonces.count > 256 { seenNonces = seenNonces.filter { now - $0.value <= 125_000 } }
        seenNonces[nonce] = now

        let result = DispatchQueue.main.sync { handle(cmd) }
        guard let json = try? JSONSerialization.data(withJSONObject: result),
              let body = String(data: json, encoding: .utf8) else { return nil }
        let sigOut = hmacHex(secret: secret, message: responseMessage(cmd: cmd, nonce: nonce, body: body))
        return try? JSONSerialization.data(withJSONObject: ["body": body, "sig": sigOut])
    }

    private func handle(_ cmd: String) -> [String: Any] {
        switch cmd {
        case "STATUS":
            return ["ok": true, "accessibility": AXIsProcessTrusted(),
                    "edgePinned": localCursorIsAtOuterEdge(), "idleMs": localMouseIdleMs()]
        case "TRIGGER_RING":
            let ok = pressKey(config.shortcutKeyCode, eventFlags(config.shortcutModifiers))
            log("ring requested, shortcut sent=\(ok)")
            return ["ok": ok, "accessibility": AXIsProcessTrusted()]
        default:
            return ["ok": false]
        }
    }
}

final class ReceiverDelegate: NSObject, NSApplicationDelegate {
    private var server: Server?
    private var service: NetService?
    private var timer: Timer?
    private let premiere = PremiereButtonTap()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let cfg = loadConfig()
        guard let secret = loadSecret() else {
            log("secret.key is missing or too short")
            exit(1)
        }
        let s = Server(config: cfg, secret: secret)
        guard s.start() else { exit(1) }
        server = s
        if cfg.advertise {
            // An empty name would publish the computer name, which often contains the owner's name.
            service = NetService(domain: "local.", type: "_mxcrossmac._udp.", name: "MXCrossMac", port: Int32(cfg.listenPort))
            service?.publish()
        }
        if cfg.premiereSideButtons {
            premiere.ensureStarted()
            timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [premiere] _ in premiere.ensureStarted() }
        }
        log("started (port \(cfg.listenPort), accessibility=\(AXIsProcessTrusted()))")
    }
}

func runTests() {
    func ip(_ s: String) -> in_addr { var a = in_addr(); inet_pton(AF_INET, s, &a); return a }
    precondition(isPrivateIPv4(ip("127.0.0.1")) && isPrivateIPv4(ip("172.16.0.1")))
    precondition(!isPrivateIPv4(ip("203.0.113.5")) && !isPrivateIPv4(ip("172.32.0.1")))
    precondition(eventFlags(["Control", "opt", "unknown"]) == [.maskControl, .maskAlternate])
    let cfg = try! JSONDecoder().decode(ReceiverConfig.self, from: Data(#"{"listenPort": 5000}"#.utf8))
    precondition(cfg.listenPort == 5000 && cfg.shortcutKeyCode == 15 && !cfg.premiereSideButtons)
    print("PASS: MXRingReceiver logic")
}

let args = CommandLine.arguments
if args.contains("--test-logic") { runTests(); exit(0) }
if args.contains("--prompt-accessibility") {
    print(AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary))
    exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = ReceiverDelegate()
app.delegate = delegate
app.run()
