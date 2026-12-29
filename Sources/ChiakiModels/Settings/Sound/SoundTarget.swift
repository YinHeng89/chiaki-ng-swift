import Foundation

/// A kind of stream whose sound support differs.
public enum SoundTarget: CaseIterable, Sendable {
    /// A PS4 stream.
    case ps4

    /// A PS5 stream.
    case ps5

    /// A PS Now cloud stream.
    case psNow

    /// A PS Cloud stream.
    case psCloud

    /// The Takion target streams of this kind run on.
    public var takionTarget: TakionTarget {
        switch self {
        case .ps4:
            .localPS4
        case .ps5:
            .localPS5
        case .psNow:
            .psNow
        case .psCloud:
            .psCloud
        }
    }

    /// Whether consoles of this kind make 3D audio at all: a PS4 and PS Now never do, whatever Takion version they
    /// are asked for.
    public var makesAudio3D: Bool {
        self == .ps5 || self == .psCloud
    }

    /// The label shown for the target.
    public var title: LocalizedStringResource {
        switch self {
        case .ps4:
            .settingsSoundTargetPs4
        case .ps5:
            .settingsSoundTargetPs5
        case .psNow:
            .settingsSoundTargetPsNow
        case .psCloud:
            .settingsSoundTargetPsCloud
        }
    }
}
