import AppKit
import ApplicationServices
import CoreGraphics
import CryptoKit
import Foundation

// MARK: - Files

/// Data directory. `MXCROSSMAC_HOME` overrides it so tests never touch a real installation.
func dataDir() -> URL {
    let dir: URL
    if let override = ProcessInfo.processInfo.environment["MXCROSSMAC_HOME"], !override.isEmpty {
        dir = URL(fileURLWithPath: override, isDirectory: true)
    } else {
        dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MXCrossMac", isDirectory: true)
    }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func loadSecret() -> Data? {
    guard let str = try? String(contentsOf: dataDir().appendingPathComponent("secret.key"), encoding: .utf8) else {
        return nil
    }
    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.count >= 32 ? Data(trimmed.utf8) : nil
}

func appendLog(_ msg: String, to fileName: String) {
    let url = dataDir().appendingPathComponent(fileName)
    let data = Data("[\(ISO8601DateFormatter().string(from: Date()))] \(msg)\n".utf8)
    if let fh = try? FileHandle(forWritingTo: url) {
        fh.seekToEndOfFile()
        fh.write(data)
        try? fh.close()
    } else {
        try? data.write(to: url)
    }
}

// MARK: - Message authentication

func hmacHex(secret: Data, message: String) -> String {
    HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: secret))
        .map { String(format: "%02x", $0) }.joined()
}

func isValidHmac(secret: Data, message: String, hex: String) -> Bool {
    let chars = Array(hex.utf8)
    guard chars.count == 64 else { return false }
    var bytes = [UInt8]()
    for i in stride(from: 0, to: 64, by: 2) {
        guard let s = String(bytes: chars[i..<i + 2], encoding: .ascii), let b = UInt8(s, radix: 16) else { return false }
        bytes.append(b)
    }
    return HMAC<SHA256>.isValidAuthenticationCode(
        Data(bytes), authenticating: Data(message.utf8), using: SymmetricKey(data: secret))
}

func requestMessage(cmd: String, ts: Int64, nonce: String) -> String { "request:\(cmd):\(ts):\(nonce)" }
func responseMessage(cmd: String, nonce: String, body: String) -> String { "response:\(cmd):\(nonce):\(body)" }

// MARK: - Cursor state

/// True when the point touches an edge of the desktop that has no neighbouring local display.
/// Universal Control parks the local cursor there while the pointer is on the other Mac.
func isPointAtOuterEdge(loc: CGPoint, frames: [CGRect], margin: CGFloat = 2.5) -> Bool {
    guard !frames.isEmpty else { return false }
    let active = frames.first(where: { $0.insetBy(dx: -1, dy: -1).contains(loc) }) ?? frames[0]
    func hasNeighbour(_ x: CGFloat, _ y: CGFloat) -> Bool {
        frames.contains { $0 != active && $0.insetBy(dx: -1, dy: -1).contains(CGPoint(x: x, y: y)) }
    }
    let reach = margin + 2
    return (abs(loc.x - active.minX) <= margin && !hasNeighbour(active.minX - reach, loc.y))
        || (abs(loc.x - active.maxX) <= margin && !hasNeighbour(active.maxX + reach, loc.y))
        || (abs(loc.y - active.minY) <= margin && !hasNeighbour(loc.x, active.minY - reach))
        || (abs(loc.y - active.maxY) <= margin && !hasNeighbour(loc.x, active.maxY + reach))
}

func localCursorIsAtOuterEdge(margin: CGFloat = 2.5) -> Bool {
    isPointAtOuterEdge(loc: NSEvent.mouseLocation, frames: NSScreen.screens.map { $0.frame }, margin: margin)
}

func localMouseIdleMs() -> Double {
    let types: [CGEventType] = [
        .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel,
        .leftMouseDragged, .rightMouseDragged, .otherMouseDown
    ]
    let idle = types
        .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
        .filter { $0 >= 0 }.min()
    return idle.map { $0 * 1000 } ?? 999_999
}
