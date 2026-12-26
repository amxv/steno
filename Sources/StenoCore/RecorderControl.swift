import Darwin
import Foundation

/// Tells kine to switch its microphone, one line each on its standard input. A line carries the moment
/// of the click, on the clock that also stamps the sound. kine makes up for a delay of up to 0.1 s.
public final class RecorderControl {
    public let input = Pipe()

    public init() {
        // kine may be gone already. That is an error to ignore, not a signal that ends steno.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    public static func line(microphone on: Bool, at uptime: TimeInterval) -> String {
        // With a comma for the decimal point, as many languages write it, kine would ignore the line.
        "microphone \(on ? "on" : "off") \(String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), uptime))\n"
    }

    /// Says whether the line was sent.
    public func setMicrophone(on: Bool, at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        do {
            try input.fileHandleForWriting.write(contentsOf: Data(Self.line(microphone: on, at: uptime).utf8))
            return true
        } catch { return false }
    }
}
