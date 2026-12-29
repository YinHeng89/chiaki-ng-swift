/// One input bound to one console control.
public struct InputBinding: Codable, Equatable, Sendable {
    /// The kind of input.
    public var source: InputSource

    /// The key, mouse or gamepad button code.
    public var code: Int

    /// The label shown for the input, such as a key name.
    public var label: String

    /// The console control it drives.
    public var target: PlayStationControl

    /// Creates a binding.
    ///
    /// - Parameters:
    ///   - source: The kind of input.
    ///   - code: The input code.
    ///   - label: The label shown for it.
    ///   - target: The control it drives.
    public init(source: InputSource, code: Int, label: String, target: PlayStationControl) {
        self.source = source
        self.code = code
        self.label = label
        self.target = target
    }
}

/// The kind of physical input a binding listens to.
public enum InputSource: String, Codable, Sendable, CaseIterable {
    /// A Mac keyboard key, by virtual key code.
    case macKey

    /// A mouse button, by button number.
    case mouseButton

    /// A gamepad button, by the input layer's button index, or a trigger read as one.
    case gamepadButton

    /// Returns whether a binding of this source can hold a code.
    ///
    /// - Parameter code: The key, mouse button or gamepad button code.
    /// - Returns: `true` for a key up to 127, a mouse button up to 7, or a gamepad button up to 25 or a trigger.
    public func accepts(_ code: Int) -> Bool {
        switch self {
        case .macKey:
            (0...127).contains(code)
        case .mouseButton:
            (0...7).contains(code)
        case .gamepadButton:
            (0...25).contains(code) || TriggerButton.codes.contains(code)
        }
    }
}
