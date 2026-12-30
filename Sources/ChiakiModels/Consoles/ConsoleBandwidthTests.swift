import Foundation

/// Whether each console's PS5 streams test the connection's bandwidth before they start, chosen in its console
/// editor.
///
/// Every console tests bandwidth unless it is turned off here. Only the consoles turned off are kept, keyed by
/// the console's hardware id, so the choice stays with the console when it is paired again.
public struct ConsoleBandwidthTests: Codable, Equatable, Sendable {
    /// The consoles that skip the test, by hardware id in upper-case hex.
    public var skipped: Set<String>

    /// Creates the choices.
    ///
    /// - Parameter skipped: The consoles that skip the test, by hardware id hex.
    public init(skipped: Set<String> = []) {
        self.skipped = skipped
    }

    /// Whether a console tests bandwidth.
    ///
    /// - Parameter console: The console's hardware id.
    /// - Returns: `false` only when the test is turned off for the console.
    public func testsBandwidth(for console: HardwareID) -> Bool {
        testsBandwidth(forHex: console.hex)
    }

    /// Whether a console tests bandwidth.
    ///
    /// - Parameter hex: The console's hardware id as hex, in either case.
    /// - Returns: `false` only when the test is turned off for the console.
    public func testsBandwidth(forHex hex: String) -> Bool {
        !skipped.contains(hex.uppercased())
    }

    /// The choices with one console's test turned on or off.
    ///
    /// - Parameters:
    ///   - enabled: Whether the console tests bandwidth.
    ///   - hex: The console's hardware id as hex, in either case.
    /// - Returns: The new choices.
    public func setting(_ enabled: Bool, forHex hex: String) -> Self {
        var copy = self
        if enabled {
            copy.skipped.remove(hex.uppercased())
        } else {
            copy.skipped.insert(hex.uppercased())
        }
        return copy
    }
}

extension ConsoleBandwidthTests: PersistedSettingValue {
    /// Stored under ``SettingKeys/consoleBandwidthTest``.
    public static var settingKey: SettingKey<ConsoleBandwidthTests> {
        SettingKeys.consoleBandwidthTest
    }

    /// The choices with upper-case keys.
    ///
    /// - Returns: The normalised choices.
    public func normalized() -> Self {
        Self(skipped: Set(skipped.map { $0.uppercased() }))
    }
}
