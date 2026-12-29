import ChiakiModels
import Testing

@Test func anAppIsNamedOnceItsWindowStaysOverTheStream() {
    var watch = CoveringAppWatch()
    #expect(watch.saw(["Notch Tool"], at: 0) == nil)
    #expect(watch.saw(["Notch Tool"], at: 5) == nil)
    #expect(watch.saw(["Notch Tool"], at: 10) == "Notch Tool")
    #expect(watch.saw(["Notch Tool"], at: 15) == nil)
}

@Test func aWindowPassingByIsNotNamed() {
    var watch = CoveringAppWatch()
    #expect(watch.saw(["Notification Center"], at: 0) == nil)
    #expect(watch.saw([], at: 5) == nil)
    #expect(watch.saw(["Notification Center"], at: 10) == nil)
    #expect(watch.saw(["Notification Center", "Notch Tool"], at: 15) == nil)
    #expect(watch.saw(["Notch Tool"], at: 25) == "Notch Tool")
}
