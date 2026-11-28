public enum FocusVerdict: String, Sendable {
    case editable, notEditable, unknown
}

public struct FocusFacts: Sendable {
    public enum Window: String, Sendable { case present, absent, unknown }

    public var window: Window
    public var role: String?
    public var subrole: String?
    public var attributes: Set<String>
    public var error: String?

    public init(window: Window = .unknown, role: String? = nil, subrole: String? = nil,
                attributes: Set<String> = [], error: String? = nil) {
        self.window = window
        self.role = role
        self.subrole = subrole
        self.attributes = attributes
        self.error = error
    }

    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    private static let controls: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXList",
        "AXTable", "AXOutline", "AXImage", "AXSlider", "AXToolbar", "AXScrollBar", "AXProgressIndicator"
    ]
    private static let textAttributes: Set<String> = [
        "AXSelectedText", "AXSelectedTextRanges", "AXNumberOfCharacters",
        "AXInsertionPointLineNumber", "AXVisibleCharacterRange", "AXSelectedTextMarkerRange",
        "AXTextInputMarkedRange", "AXTextInputMarkedTextMarkerRange"
    ]

    public var verdict: FocusVerdict {
        guard error == nil else { return .unknown }
        if window == .absent { return .notEditable }
        guard window == .present else { return .unknown }
        if attributes.contains("AXSelectedTextRange") || subrole == "AXSearchField" { return .editable }
        guard let role else { return .unknown }
        if Self.textRoles.contains(role) { return .editable }
        if Self.controls.contains(role), attributes.isDisjoint(with: Self.textAttributes) { return .notEditable }
        return .unknown
    }
}
