/// The state machine for a button that turns the right stick into a touchpad finger while held.
///
/// A short press without moving the stick is passed on as a touchpad click; moving the stick past
/// ``touchThreshold`` while held places a finger that follows the stick. Pressing the stick in while held clicks
/// under the finger, or in the middle when the stick has not moved, so any part of the touchpad can be clicked.
///
/// Every click, a tap of the button or a press of the stick, is queued as a click of its own, a stick click with the
/// finger it pressed. A click runs at least ``clickMicroseconds``, and a stick click as long as the stick is held,
/// whatever the button does meanwhile, and the touchpad is let go ``clickGapMicroseconds`` before each next click,
/// as events are sent a batch at a time and a shorter click or release could fall between sends. Only a tick ends a
/// click or starts the next, one step a tick, so a late batch of events never holds a whole click or two clicks run
/// into one: each tick is sent on its own. Times are counted from ticks too, never from an event's own time.
public struct TouchButton: Equatable, Sendable {
    /// Where the button is.
    public enum Phase: Equatable, Sendable {
        /// Not pressed.
        case idle

        /// Pressed, stick not moved enough yet.
        case held

        /// A finger follows the stick.
        case touching(ControllerTouch)
    }

    /// A touchpad click: a tap of the button, or a press of the stick under the finger.
    public struct StickClick: Equatable, Sendable {
        /// The finger a stick click presses, kept until it ends, or `nil` for a tap of the button.
        public var finger: ControllerTouch?

        /// Whether the touchpad is pressed for it; until then it waits its turn.
        public var down: Bool

        /// The tick from which its least time counts, in microseconds: the first after it pressed, so after it was
        /// sent, as an event's own time can be well before its batch is sent.
        public var counted: UInt64?

        /// Whether the stick press that made it is still held.
        public var stickHeld: Bool
    }

    /// How long a tap click lasts, in microseconds, and the least a stick click lasts.
    public static let clickMicroseconds: UInt64 = 100_000

    /// How long the touchpad is let go before each next stick click, in microseconds.
    public static let clickGapMicroseconds: UInt64 = 30000

    /// The most stick clicks waiting at once; presses beyond it are let go of.
    public static let queuedClicks = 8

    /// The stick deflection that places a finger.
    public static let touchThreshold = 0.25

    /// How far from the centre full deflection reaches, as a fraction of the touchpad.
    public static let reach = 0.45

    /// The console touchpad.
    public let surface: TouchpadSurface

    /// The current phase.
    public private(set) var phase = Phase.idle

    /// The clicks, the first running and the rest waiting their turn.
    public private(set) var stickClicks: [StickClick] = []

    private var nextID: UInt8 = 0

    /// Where the stick last was, so a finger put down by a press goes where the stick is, though under the
    /// threshold.
    private var lastStickX = 0.0
    private var lastStickY = 0.0

    /// When the last click let go, in microseconds, so the next waits for the gap.
    private var lastRelease: UInt64?

    /// Whether the stick was pressed in to click while the button was held, so letting go of the button does not
    /// click again.
    private var clickedWhileHeld = false

    /// Whether the stick press belongs to the click, so neither its release nor the press reaches the console.
    public private(set) var ownsStickPress = false

    /// Creates an idle button.
    ///
    /// - Parameter surface: The console touchpad.
    public init(surface: TouchpadSurface) {
        self.surface = surface
    }

    /// Whether the right stick is withheld from the console.
    public var capturesRightStick: Bool {
        switch phase {
        case .held, .touching:
            true
        case .idle:
            false
        }
    }

    /// Whether a click is being passed on.
    public var clicking: Bool {
        stickClicks.first?.down == true
    }

    /// The finger: the first click's while it presses or a stick click waits, so a tap presses with no finger, and
    /// otherwise the one following the stick.
    public var touch: ControllerTouch? {
        if let first = stickClicks.first, first.down || first.finger != nil {
            return first.finger
        }
        if case .touching(let touch) = phase {
            return touch
        }
        return nil
    }

    /// Records the button going down or up.
    ///
    /// - Parameters:
    ///   - down: Whether it was pressed.
    ///   - now: The time in microseconds.
    public mutating func press(down: Bool, at now: UInt64) {
        switch (phase, down) {
        case (.idle, true):
            clickedWhileHeld = false
            phase = .held
        case (.held, false) where !clickedWhileHeld:
            // A tap clicks, in turn with any other click
            phase = .idle
            if stickClicks.count < Self.queuedClicks {
                stickClicks.append(StickClick(finger: nil, down: false, counted: nil, stickHeld: false))
            }
            _ = advanceStickClicks(at: now, ending: false)
        case (.held, false), (.touching, false):
            phase = .idle
            liftStickClicks(at: now)
        case (.held, true), (.touching, true), (.idle, false):
            break
        }
    }

    /// Records the stick being pressed in or let go. Only a press while the button is held clicks; one that began
    /// before is left to whatever else it does.
    ///
    /// - Parameters:
    ///   - down: Whether it was pressed.
    ///   - now: The time in microseconds.
    /// - Returns: Whether the press or release belongs to the click, and so must not reach the console.
    public mutating func pressStick(down: Bool, at now: UInt64) -> Bool {
        if down {
            let finger: ControllerTouch
            switch phase {
            case .held:
                // The finger goes down where the stick is, though it has not moved past the threshold, so the
                // stick's next small move does not drag it
                finger = newFinger(at: point(x: lastStickX, y: lastStickY))
                phase = .touching(finger)
            case .touching(let touch):
                finger = touch
            case .idle:
                return false
            }
            ownsStickPress = true
            clickedWhileHeld = true
            if stickClicks.count < Self.queuedClicks {
                stickClicks.append(StickClick(finger: finger, down: false, counted: nil, stickHeld: true))
            }
            _ = advanceStickClicks(at: now, ending: false)
            return true
        }
        guard ownsStickPress else {
            return false
        }
        ownsStickPress = false
        if let last = stickClicks.indices.last {
            stickClicks[last].stickHeld = false
        }
        _ = advanceStickClicks(at: now, ending: false)
        return true
    }

    /// Records the stick position, placing or moving the finger.
    ///
    /// - Parameters:
    ///   - x: The horizontal deflection, -1 to 1.
    ///   - y: The vertical deflection, -1 to 1.
    public mutating func stick(x: Double, y: Double) {
        let magnitude = (x * x + y * y).squareRoot()
        lastStickX = x
        lastStickY = y
        switch phase {
        case .held where magnitude > Self.touchThreshold:
            phase = .touching(newFinger(at: point(x: x, y: y)))
        case .touching(let current):
            var touch = point(x: x, y: y)
            touch.id = current.id
            phase = .touching(touch)
            // Clicks under this finger move with it, as a finger pressed on a touchpad drags
            for index in stickClicks.indices where stickClicks[index].finger?.id == current.id {
                stickClicks[index].finger = touch
            }
        case .idle, .held:
            break
        }
    }

    /// Moves the clicks on: ends the running one once its time is up, and presses the next after the gap.
    ///
    /// - Parameter now: The time in microseconds.
    /// - Returns: `true` when what is sent changed.
    public mutating func tick(at now: UInt64) -> Bool {
        advanceStickClicks(at: now, ending: true)
    }

    /// Returns to idle.
    public mutating func reset() {
        phase = .idle
        stickClicks.removeAll()
        lastRelease = nil
        lastStickX = 0
        lastStickY = 0
        clickedWhileHeld = false
        ownsStickPress = false
    }

    /// Lifts the finger when the button is let go: stick clicks still waiting do not press, and a running one ends
    /// once it has lasted its least time. Taps still click. The stick press stays the click's until let go.
    private mutating func liftStickClicks(at now: UInt64) {
        stickClicks = stickClicks.enumerated().compactMap { index, click in
            if index == 0, click.down {
                var running = click
                running.stickHeld = false
                return running
            }
            return click.finger == nil
                ? click
                : nil
        }
        _ = advanceStickClicks(at: now, ending: false)
    }

    /// Moves the clicks on by one step: ends the running click once it is let go and has lasted its least time, or
    /// presses the next once the touchpad has been let go for the gap.
    ///
    /// - Parameters:
    ///   - now: The time in microseconds.
    ///   - ending: Whether the running click may end, only on a tick, so its end is sent apart from its start.
    /// - Returns: Whether what is sent changed.
    private mutating func advanceStickClicks(at now: UInt64, ending: Bool) -> Bool {
        guard let first = stickClicks.first else {
            return false
        }
        if first.down {
            guard ending else {
                return false
            }
            guard let counted = first.counted else {
                // The first tick since it pressed starts its least time
                stickClicks[0].counted = now
                return false
            }
            guard !first.stickHeld, now >= counted + Self.clickMicroseconds else {
                return false
            }
            stickClicks.removeFirst()
            lastRelease = now
            return true
        }
        // The release is counted from the tick that sent it; an event's own time is never later than when it is
        // handled, so the gap is never cut short
        guard lastRelease.map({ now >= $0 + Self.clickGapMicroseconds }) ?? true else {
            return false
        }
        stickClicks[0].down = true
        stickClicks[0].counted = ending
            ? now
            : nil
        return true
    }

    private mutating func newFinger(at point: ControllerTouch) -> ControllerTouch {
        var touch = point
        touch.id = nextID
        nextID = (nextID + 1) & 0x7f
        return touch
    }

    private func point(x: Double, y: Double) -> ControllerTouch {
        surface.point(normalizedX: 0.5 + max(-1, min(1, x)) * Self.reach,
                      normalizedY: 0.5 + max(-1, min(1, y)) * Self.reach)
    }
}
