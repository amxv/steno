import Foundation

/// What was on screen in the window a dictation goes to, read when recording
/// starts. Cleanup uses it to spell names, terms and identifiers the way they
/// appear on screen. It is never stored in history; a developer capture keeps the
/// terms and the screenshot's size, not the screenshot.
public struct ScreenContext: Sendable, Equatable {
    /// The longest edge of the screenshot, in pixels. At this size the cleanup model
    /// reads interface text reliably for about 1,300 image tokens.
    public static let maxImageEdge = 1280

    /// The app the window belongs to. Cleanup uses the context only when the
    /// dictation is delivered to the same app.
    public var processID: Int32
    /// A JPEG of the focused window, or nil without Screen Recording permission.
    public var image: Data?
    public var imageWidth = 0
    public var imageHeight = 0
    /// Names and identifiers read from the window's accessibility tree, spelled exactly.
    public var terms: [String]

    public init(processID: Int32, image: Data? = nil, imageWidth: Int = 0, imageHeight: Int = 0, terms: [String] = []) {
        self.processID = processID
        self.image = image
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.terms = terms
    }

    public var isEmpty: Bool { image == nil && terms.isEmpty }

    /// The same context for a provider that only reads text.
    public func withoutImage() -> ScreenContext {
        ScreenContext(processID: processID, terms: terms)
    }
}
