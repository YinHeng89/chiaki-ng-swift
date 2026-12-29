import ChiakiModels
import Foundation
import Testing

private func pad(_ preset: InputPreset, _ target: PlayStationControl) -> [Int] {
    preset.bindings.filter { $0.source == .gamepadButton && $0.target == target }.map(\.code)
}

@Test func aTriggerPressesPastSixtyOf255AndLetsGoAtFifty() {
    let pull = { (amount: Int) in amount * 32767 / 255 + 1 }
    #expect(!TriggerButton.isPressed(0, wasPressed: false))
    #expect(!TriggerButton.isPressed(pull(60), wasPressed: false))
    #expect(TriggerButton.isPressed(pull(61), wasPressed: false))
    #expect(TriggerButton.isPressed(pull(55), wasPressed: true))
    #expect(!TriggerButton.isPressed(pull(50), wasPressed: true))
}

@Test func triggerBindingsAreSavedWhereOlderBuildsDoNotLook() throws {
    var preset = InputPreset.standard
    preset.assign(InputBinding(source: .gamepadButton, code: TriggerButton.left, label: "", target: .cross))
    let stored = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(preset))
        as? [String: Any])
    let bindings = try #require(stored["bindings"] as? [[String: Any]])
    let pad = bindings.filter { $0["source"] as? String == InputSource.gamepadButton.rawValue }
    #expect(!pad.isEmpty)
    #expect(pad.allSatisfy { ($0["code"] as? Int).map { (0...25).contains($0) } ?? false })
    #expect((stored["triggerBindings"] as? [[String: Any]])?.count == 2)
    #expect(try JSONDecoder().decode(InputPreset.self, from: JSONEncoder().encode(preset)) == preset)
    #expect(try JSONDecoder()
        .decode(InputPreset.self, from: JSONEncoder().encode(InputPreset.standard)) == .standard)
}

@Test func theStandardPresetSendsEachTriggerAsItIs() {
    let standard = InputPreset.standard
    #expect(pad(standard, .leftTrigger) == [TriggerButton.left])
    #expect(pad(standard, .rightTrigger) == [TriggerButton.right])
    #expect(standard.routedTriggers(left: 1000, right: 2000) == (1000, 2000))
    #expect(!standard.triggerPressesButton(TriggerButton.left))
}

@Test func assigningATriggerToAButtonSwapsAndStopsItsAnalogPull() {
    var preset = InputPreset.standard
    let change = preset.assign(InputBinding(source: .gamepadButton, code: TriggerButton.left, label: "",
                                            target: .cross))
    #expect(change.displaced == .leftTrigger)
    #expect(pad(preset, .cross) == [TriggerButton.left])
    #expect(pad(preset, .leftTrigger) == [0])
    #expect(preset.triggerPressesButton(TriggerButton.left))
    #expect(preset.routedTriggers(left: 30000, right: 2000) == (0, 2000))
}

@Test func swappedTriggersStayAnalog() {
    var preset = InputPreset.standard
    preset.assign(InputBinding(source: .gamepadButton, code: TriggerButton.right, label: "",
                               target: .leftTrigger))
    #expect(pad(preset, .rightTrigger) == [TriggerButton.left])
    #expect(preset.routedTriggers(left: 1000, right: 2000) == (2000, 1000))
    #expect(!preset.triggerPressesButton(TriggerButton.left))
}

@Test func aClearedTriggerSendsNothing() {
    var preset = InputPreset.standard
    preset.clear(.leftTrigger, source: .gamepadButton)
    #expect(preset.routedTriggers(left: 30000, right: 2000) == (0, 2000))
    #expect(!preset.triggerPressesButton(TriggerButton.left))
}

@Test func presetsSavedBeforeTriggersCouldBeBoundKeepTheirTriggersOnce() throws {
    var configuration = ControlsConfiguration()
    configuration.presets[0].bindings.removeAll { TriggerButton.codes.contains($0.code) }
    configuration.presets[0].bindings.append(InputBinding(source: .gamepadButton, code: 3, label: "",
                                                          target: .rightTrigger))
    configuration.presets[0].bindings.removeAll { $0.source == .gamepadButton && $0.target == .triangle }
    var stored = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(configuration))
        as? [String: Any])
    stored.removeValue(forKey: "triggersBindable")
    let upgraded = try JSONDecoder().decode(ControlsConfiguration.self,
                                            from: JSONSerialization.data(withJSONObject: stored))
    #expect(pad(upgraded.presets[0], .leftTrigger) == [TriggerButton.left])
    #expect(pad(upgraded.presets[0], .rightTrigger) == [3])
    #expect(try upgraded.validated() == upgraded)

    var cleared = upgraded
    cleared.presets[0].clear(.leftTrigger, source: .gamepadButton)
    let reloaded = try JSONDecoder().decode(ControlsConfiguration.self, from: JSONEncoder().encode(cleared))
    #expect(pad(reloaded.presets[0], .leftTrigger).isEmpty)
}

@Test func anOldStandardPresetBecomesTheStandardPreset() throws {
    var configuration = ControlsConfiguration()
    configuration.presets[0].bindings.removeAll { TriggerButton.codes.contains($0.code) }
    var stored = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(configuration))
        as? [String: Any])
    stored.removeValue(forKey: "triggersBindable")
    let upgraded = try JSONDecoder().decode(ControlsConfiguration.self,
                                            from: JSONSerialization.data(withJSONObject: stored))
    #expect(upgraded.presets[0] == .standard)
}

@Test func gyroHoldOnATriggerLeavesItsPullAlone() {
    var preset = InputPreset.standard
    preset.bindings.insert(InputBinding(source: .gamepadButton, code: TriggerButton.left, label: "",
                                        target: .gyroHold), at: 0)
    #expect(preset.analogTarget(ofTrigger: TriggerButton.left) == .leftTrigger)
    #expect(!preset.triggerPressesButton(TriggerButton.left))
    #expect(preset.routedTriggers(left: 30000, right: 0) == (30000, 0))
}
