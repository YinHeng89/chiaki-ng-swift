@testable import ChiakiFeatures
import ChiakiModels
import Foundation
import Testing

@Test func savedPictureSettingsWithoutTheFullScreenFieldOpenFullScreen() throws {
    let saved = try JSONEncoder().encode(PictureSettings())
    var object = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
    #expect(object["fullScreenStreams"] as? Bool == true)
    object.removeValue(forKey: "fullScreenStreams")
    let legacy = try JSONSerialization.data(withJSONObject: object)
    #expect(try JSONDecoder().decode(PictureSettings.self, from: legacy).fullScreenStreams)
    var windowed = PictureSettings()
    windowed.fullScreenStreams = false
    let decoded = try JSONDecoder().decode(PictureSettings.self, from: JSONEncoder().encode(windowed))
    #expect(!decoded.fullScreenStreams)
}
