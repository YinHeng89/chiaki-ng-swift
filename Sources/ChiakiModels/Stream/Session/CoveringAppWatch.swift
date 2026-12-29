import Foundation

/// Decides when to say that another app's window sits over a full-screen stream, which can hold the screen at a
/// lower rate.
///
/// An app counts once its windows have stayed over the picture for ``lingering``, so a notification banner, Control
/// Center or the menu bar passing by says nothing. Each app is named at most once a stream.
public struct CoveringAppWatch: Equatable, Sendable {
    /// How long an app's windows must stay over the picture before it is named.
    public static let lingering: TimeInterval = 10

    /// How often to look.
    public static let interval = Duration.seconds(5)

    private var since: [String: TimeInterval] = [:]
    private var named: Set<String> = []

    /// Creates a watch that has seen nothing.
    public init() {
    }

    /// Takes what is over the picture now.
    ///
    /// - Parameters:
    ///   - apps: The apps with windows over the picture in full screen.
    ///   - time: The current time, in seconds.
    /// - Returns: An app to name now, which is never named again this stream, or `nil`.
    public mutating func saw(_ apps: [String], at time: TimeInterval) -> String? {
        since = since.filter { apps.contains($0.key) }
        for app in apps where since[app] == nil {
            since[app] = time
        }
        guard let app = apps
            .first(where: { !named.contains($0) && time - (since[$0] ?? time) >= Self.lingering })
        else {
            return nil
        }
        named.insert(app)
        return app
    }
}
