import Foundation

/// The two analog triggers read as gamepad buttons, so a binding can move them like any other button.
///
/// A trigger bound to a button presses it once pulled past ``pressedAbove`` of 255, and lets go at
/// ``releasedAtOrBelow``. A trigger bound to either
/// trigger stays analog, and one bound to nothing sends nothing.
public enum TriggerButton {
    /// The gamepad button code of the left trigger.
    public static let left = 200

    /// The gamepad button code of the right trigger.
    public static let right = 201

    /// Both trigger codes, left first.
    public static let codes = [left, right]

    /// How far, of 255, a trigger must be pulled past to count as pressed.
    public static let pressedAbove = 60

    /// How far, of 255, a pressed trigger must come back to count as released, a little short of
    /// ``pressedAbove`` so a trigger resting at the line does not press and release over and over.
    public static let releasedAtOrBelow = 50

    /// Returns the trigger button code read from a controller axis.
    ///
    /// - Parameter axis: The axis index: 4 is the left trigger and 5 the right.
    /// - Returns: The code, or `nil` for a stick axis.
    public static func code(forAxis axis: Int) -> Int? {
        switch axis {
        case 4:
            left
        case 5:
            right
        default:
            nil
        }
    }

    /// Returns how far a trigger is pulled, from its raw axis value.
    ///
    /// - Parameter value: The axis value, 0 to 32767.
    /// - Returns: The pull, 0 to 255.
    public static func amount(_ value: Int) -> Int {
        max(0, min(255, value * 255 / 32767))
    }

    /// Returns whether a trigger counts as pressed at an axis value.
    ///
    /// - Parameters:
    ///   - value: The trigger's axis value, 0 to 32767.
    ///   - wasPressed: Whether it counted as pressed before.
    /// - Returns: `true` once pulled past ``pressedAbove``, until it comes back to ``releasedAtOrBelow``.
    public static func isPressed(_ value: Int, wasPressed: Bool) -> Bool {
        amount(value) > (wasPressed
            ? releasedAtOrBelow
            : pressedAbove)
    }
}

extension InputPreset {
    /// Returns which trigger a physical trigger's analog travel drives.
    ///
    /// - Parameter code: ``TriggerButton/left`` or ``TriggerButton/right``.
    /// - Returns: The trigger it drives, or `nil` when it is bound to a button or to nothing.
    public func analogTarget(ofTrigger code: Int) -> PlayStationControl? {
        let target = control(ofTrigger: code)
        return target == .leftTrigger || target == .rightTrigger
            ? target
            : nil
    }

    /// The control a physical trigger is bound to, leaving out gyro hold, which shares its input on purpose.
    private func control(ofTrigger code: Int) -> PlayStationControl? {
        bindings.first { $0.source == .gamepadButton && $0.code == code && $0.target != .gyroHold }?.target
    }

    /// Whether a physical trigger is bound to a control that is not a trigger, so it presses that control.
    ///
    /// - Parameter code: ``TriggerButton/left`` or ``TriggerButton/right``.
    /// - Returns: `true` when it is bound to a button.
    public func triggerPressesButton(_ code: Int) -> Bool {
        control(ofTrigger: code).map { $0 != .leftTrigger && $0 != .rightTrigger } ?? false
    }

    /// Routes the raw trigger axes to the triggers they drive.
    ///
    /// - Parameters:
    ///   - left: The left trigger's axis value.
    ///   - right: The right trigger's axis value.
    /// - Returns: The axis values for the left and right triggers; one driven by both keeps the stronger, and
    ///   one driven by neither is 0.
    public func routedTriggers(left: Int, right: Int) -> (left: Int, right: Int) {
        var routed = (left: 0, right: 0)
        for (code, value) in zip(TriggerButton.codes, [left, right]) {
            switch analogTarget(ofTrigger: code) {
            case .leftTrigger:
                routed.left = max(routed.left, value)
            case .rightTrigger:
                routed.right = max(routed.right, value)
            default:
                break
            }
        }
        return routed
    }

    /// Binds each trigger to itself where neither its code nor its control has a gamepad binding: presets saved
    /// before triggers could be bound sent both triggers as they are.
    mutating func bindUnboundTriggers() {
        let pad = bindings.filter { $0.source == .gamepadButton }
        for (code, target) in zip(TriggerButton.codes, [PlayStationControl.leftTrigger, .rightTrigger])
            where !pad.contains(where: { $0.code == code || $0.target == target }) {
            bindings.append(InputBinding(source: .gamepadButton, code: code, label: "", target: target))
        }
    }
}
