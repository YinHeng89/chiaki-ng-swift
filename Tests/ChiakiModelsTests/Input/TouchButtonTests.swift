import ChiakiModels
import Foundation
import Testing

@Test func tappingTheTouchButtonClicksBriefly() {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 1_000)
    #expect(button.capturesRightStick)
    #expect(!button.clicking)
    button.press(down: false, at: 2_000)
    _ = button.tick(at: 2_000)
    #expect(button.clicking)
    let early = button.tick(at: 2_000 + TouchButton.clickMicroseconds - 1)
    #expect(!early)
    let done = button.tick(at: 2_000 + TouchButton.clickMicroseconds)
    #expect(done)
    #expect(button.phase == .idle)
}

@Test func holdingTheTouchButtonAndMovingTheStickTouchesWithoutClicking() throws {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    button.stick(x: 0.1, y: 0)
    #expect(button.touch == nil)
    button.stick(x: 1, y: 0)
    let first = try #require(button.touch)
    #expect(first.x == TouchpadSurface.ps5.point(normalizedX: 0.95, normalizedY: 0.5).x)
    button.stick(x: 0, y: -1)
    let moved = try #require(button.touch)
    #expect(moved.id == first.id)
    #expect(moved.y < first.y)
    button.press(down: false, at: 10)
    #expect(button.phase == .idle)
    #expect(!button.clicking)
    button.press(down: true, at: 20)
    button.stick(x: -1, y: 0)
    #expect(try #require(button.touch).id != first.id)
}

@Test func pressingTheStickWhileHeldClicksUnderTheFinger() throws {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    button.stick(x: 0, y: -1)
    let finger = try #require(button.touch)
    let pressed = button.pressStick(down: true, at: 10)
    _ = button.tick(at: 10)
    #expect(pressed)
    #expect(button.clicking)
    #expect(button.touch == finger)
    let released = button.pressStick(down: false, at: 10 + TouchButton.clickMicroseconds)
    #expect(released)
    // The click ends on the next tick, so its end is sent apart from its start
    #expect(button.clicking)
    let ended = button.tick(at: 10 + TouchButton.clickMicroseconds)
    #expect(ended)
    #expect(!button.clicking)
    #expect(button.touch == finger)
    // Letting go of the button afterwards lifts the finger without a second, tap click
    button.press(down: false, at: 500_000)
    #expect(button.phase == .idle)
    #expect(!button.clicking)
    #expect(button.touch == nil)
}

@Test func pressingTheStickWithoutMovingItClicksTheMiddleForAtLeastAClick() throws {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    let pressed = button.pressStick(down: true, at: 10)
    _ = button.tick(at: 10)
    #expect(pressed)
    let middle = TouchpadSurface.ps5.point(normalizedX: 0.5, normalizedY: 0.5)
    let finger = try #require(button.touch)
    #expect(finger.x == middle.x && finger.y == middle.y)
    // A quick press still clicks long enough to reach the console
    let released = button.pressStick(down: false, at: 20)
    #expect(released)
    #expect(button.clicking)
    let early = button.tick(at: 10 + TouchButton.clickMicroseconds - 1)
    #expect(!early)
    let done = button.tick(at: 10 + TouchButton.clickMicroseconds)
    #expect(done)
    #expect(!button.clicking)
    // The finger stays where it went down while the button is held
    #expect(button.touch == finger)
    button.press(down: false, at: 500_000)
    #expect(!button.clicking)
}

@Test func lettingGoOfTheButtonFirstEndsTheClickWithItsFingerAndKeepsTheStickPress() throws {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    button.stick(x: -1, y: -1)
    let finger = try #require(button.touch)
    let pressed = button.pressStick(down: true, at: 10)
    _ = button.tick(at: 10)
    #expect(pressed)
    button.press(down: false, at: 20)
    #expect(button.phase == .idle)
    // The click keeps its finger until it has lasted its least time, then lets go
    #expect(button.clicking)
    #expect(button.touch == finger)
    let done = button.tick(at: 10 + TouchButton.clickMicroseconds)
    #expect(done)
    #expect(!button.clicking)
    #expect(button.touch == nil)
    // The stick press stays the click's until let go, so it never reaches the console
    #expect(button.ownsStickPress)
    let released = button.pressStick(down: false, at: 200_000)
    #expect(released)
    #expect(!button.ownsStickPress)
}

@Test func aStickPressHeldBeforeTheButtonIsLeftAlone() {
    var button = TouchButton(surface: .ps5)
    let early = button.pressStick(down: true, at: 0)
    #expect(!early)
    button.press(down: true, at: 10)
    let released = button.pressStick(down: false, at: 20)
    #expect(!released)
    // The button's own tap still clicks
    button.press(down: false, at: 30)
    #expect(button.clicking)
}

@Test func twoQuickStickClicksReachTheConsoleAsTwo() {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    let first = button.pressStick(down: true, at: 10)
    _ = button.tick(at: 10)
    let firstUp = button.pressStick(down: false, at: 20)
    let second = button.pressStick(down: true, at: 60)
    let secondUp = button.pressStick(down: false, at: 90)
    #expect(first && firstUp && second && secondUp)
    // The first runs its least time, then the touchpad is let go before the second presses
    #expect(button.clicking)
    let firstEnded = button.tick(at: 10 + TouchButton.clickMicroseconds)
    #expect(firstEnded)
    #expect(!button.clicking)
    #expect(button.touch != nil)
    let gapEnd = 10 + TouchButton.clickMicroseconds + TouchButton.clickGapMicroseconds
    let secondPressed = button.tick(at: gapEnd)
    #expect(secondPressed)
    #expect(button.clicking)
    let secondEnded = button.tick(at: gapEnd + TouchButton.clickMicroseconds)
    #expect(secondEnded)
    #expect(!button.clicking)
}

@Test func pressingTheButtonAgainDoesNotCutAStickClickShort() throws {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    let pressed = button.pressStick(down: true, at: 10)
    _ = button.tick(at: 10)
    let released = button.pressStick(down: false, at: 20)
    #expect(pressed && released)
    button.press(down: false, at: 30)
    button.press(down: true, at: 40)
    #expect(button.clicking)
    let early = button.tick(at: 10 + TouchButton.clickMicroseconds - 1)
    #expect(!early)
    #expect(button.clicking)
    let done = button.tick(at: 10 + TouchButton.clickMicroseconds)
    #expect(done)
    #expect(!button.clicking)
}

/// Counts the clicks the console sees, ticking every millisecond from `start` to `end`.
private func clicks(_ button: inout TouchButton, from start: UInt64, to end: UInt64) -> Int {
    var count = 0
    var was = button.clicking
    for time in stride(from: start, through: end, by: 1000) {
        _ = button.tick(at: time)
        if button.clicking, !was {
            count += 1
        }
        was = button.clicking
    }
    return count
}

@Test func everyQuickStickPressIsAClickOfItsOwn() {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    var owned = true
    for start: UInt64 in [0, 40000, 80000] {
        owned = button.pressStick(down: true, at: start) && owned
        owned = button.pressStick(down: false, at: start + 20000) && owned
    }
    #expect(owned)
    // The first is pressed already; two more follow, each after a release
    let later = clicks(&button, from: 1000, to: 1_000_000)
    #expect(later == 2)
    #expect(!button.clicking)
}

@Test func aReleaseAndPressInOneBatchStillLetGoBetween() {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    let first = button.pressStick(down: true, at: 0)
    _ = button.tick(at: 0)
    // Held past its least time, then let go and pressed again at the same moment, as in one batch
    let released = button.pressStick(down: false, at: 300_000)
    let again = button.pressStick(down: true, at: 300_000)
    #expect(first && released && again)
    // Only ticks end the first and press the second, each sent on its own with a release between
    #expect(button.clicking)
    let ended = button.tick(at: 300_000)
    #expect(ended)
    #expect(!button.clicking)
    let early = button.tick(at: 300_000 + TouchButton.clickGapMicroseconds - 1)
    #expect(!early)
    let pressed = button.tick(at: 300_000 + TouchButton.clickGapMicroseconds)
    #expect(pressed)
    #expect(button.clicking)
}

@Test func aLateBatchHoldingAWholeClickStillSendsIt() {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    // A stalled batch: the press and a release well past the least time come together
    let pressed = button.pressStick(down: true, at: 0)
    let released = button.pressStick(down: false, at: 150_000)
    #expect(pressed && released)
    #expect(button.clicking)
    // Sent at 150 ms; its least time counts from the tick after that, not from the press's own time
    let counted = button.tick(at: 150_000)
    #expect(!counted)
    #expect(button.clicking)
    let early = button.tick(at: 150_000 + TouchButton.clickMicroseconds - 1)
    #expect(!early)
    let ended = button.tick(at: 150_000 + TouchButton.clickMicroseconds)
    #expect(ended)
    #expect(!button.clicking)
}

@Test func aClickPressedInANewHoldUsesThatHoldsFinger() throws {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    button.stick(x: -1, y: -1)
    let corner = try #require(button.touch)
    let first = button.pressStick(down: true, at: 0)
    _ = button.tick(at: 0)
    button.press(down: false, at: 20000)
    button.press(down: true, at: 40000)
    // The stick is back in the middle, as the lane reports when the button goes down
    button.stick(x: 0, y: 0)
    let firstUp = button.pressStick(down: false, at: 50000)
    let second = button.pressStick(down: true, at: 70000)
    #expect(first && firstUp && second)
    // The first click keeps its corner finger until it ends; the next presses under the new hold's middle finger
    #expect(button.touch == corner)
    _ = button.tick(at: TouchButton.clickMicroseconds)
    _ = button.tick(at: TouchButton.clickMicroseconds + TouchButton.clickGapMicroseconds)
    #expect(button.clicking)
    let finger = try #require(button.touch)
    let middle = TouchpadSurface.ps5.point(normalizedX: 0.5, normalizedY: 0.5)
    #expect(finger.id != corner.id)
    #expect(finger.x == middle.x && finger.y == middle.y)
}

@Test func aTapAfterAStickClickIsAClickOfItsOwnWithNoFinger() throws {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    button.stick(x: -1, y: -1)
    let pressed = button.pressStick(down: true, at: 0)
    _ = button.tick(at: 0)
    let released = button.pressStick(down: false, at: 10000)
    #expect(pressed && released)
    button.press(down: false, at: 20000)
    // A tap while the stick click still runs waits its turn, after a release
    button.press(down: true, at: 50000)
    button.press(down: false, at: 70000)
    #expect(button.touch != nil)
    let count = clicks(&button, from: 1000, to: 1_000_000)
    #expect(count == 1)
    #expect(!button.clicking)
    #expect(button.touch == nil)
}

@Test func aStickClickAfterATapWaitsForTheTapToEnd() {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    button.press(down: false, at: 10000)
    _ = button.tick(at: 10000)
    #expect(button.clicking)
    #expect(button.touch == nil)
    // Held again at once and the stick pressed: the tap is not cut short, and the stick click follows it
    button.press(down: true, at: 20000)
    let pressed = button.pressStick(down: true, at: 30000)
    let released = button.pressStick(down: false, at: 40000)
    #expect(pressed && released)
    #expect(button.clicking)
    #expect(button.touch == nil)
    let count = clicks(&button, from: 11000, to: 1_000_000)
    #expect(count == 1)
    #expect(!button.clicking)
}

@Test func aPressBeforeTheStickMovesFarPutsTheFingerWhereTheStickIs() throws {
    var button = TouchButton(surface: .ps5)
    button.press(down: true, at: 0)
    // Resting a little off centre, under the threshold
    button.stick(x: 0.2, y: 0)
    #expect(button.touch == nil)
    let pressed = button.pressStick(down: true, at: 10)
    #expect(pressed)
    let finger = try #require(button.touch)
    let atStick = TouchpadSurface.ps5.point(normalizedX: 0.5 + 0.2 * TouchButton.reach, normalizedY: 0.5)
    #expect(finger.x == atStick.x && finger.y == atStick.y)
    // The jiggle a press brings does not drag it across the touchpad
    button.stick(x: 0.2, y: 0)
    let still = try #require(button.touch)
    #expect(still.x == finger.x && still.y == finger.y)
}
