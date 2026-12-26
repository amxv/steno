import AppKit
import StenoCore

extension NSScreen {
    /// Where the pill appears. A test copy keeps to the Mac's own display, so that it stays out of the way
    /// of someone who works on an external one.
    static var forPill: NSScreen? { (Places.current.isTestCopy ? builtIn : nil) ?? main }

    /// Nil on a Mac without one, or with the lid closed.
    static var builtIn: NSScreen? { screens.first { CGDisplayIsBuiltin($0.displayID) != 0 } }

    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
