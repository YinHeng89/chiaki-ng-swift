import ChiakiModels
import Foundation
import Testing

@Test func aConsoleWithoutAChoiceTestsBandwidth() throws {
    let console = try #require(HardwareID(hex: "aabbccddeeff"))
    #expect(ConsoleBandwidthTests().testsBandwidth(for: console))
}

@Test func turningTheTestOffIsKeptPerConsoleWhateverTheHexCase() throws {
    let den = try #require(HardwareID(hex: "aabbccddeeff"))
    let lounge = try #require(HardwareID(hex: "112233445566"))
    let tests = ConsoleBandwidthTests().setting(false, forHex: "aabbccddeeff")
    #expect(!tests.testsBandwidth(for: den))
    #expect(!tests.testsBandwidth(forHex: "AABBCCDDEEFF"))
    #expect(tests.testsBandwidth(for: lounge))
    #expect(tests.setting(true, forHex: "AABBCCDDEEFF") == ConsoleBandwidthTests())
}

@Test func aConsoleTurnedOffRoundTripsThroughStorage() throws {
    let tests = ConsoleBandwidthTests().setting(false, forHex: "aabbccddeeff")
    let decoded = try JSONDecoder().decode(ConsoleBandwidthTests.self, from: JSONEncoder().encode(tests))
    #expect(decoded == tests)
    #expect(SettingKeys.consoleBandwidthTest.defaultValue == ConsoleBandwidthTests())
}

@Test func storedChoicesFoldKeysToUpperCase() throws {
    let saved = try SettingKeys.consoleBandwidthTest
        .validate(ConsoleBandwidthTests(skipped: ["aabbccddeeff"]))
    #expect(saved.skipped == ["AABBCCDDEEFF"])
}
