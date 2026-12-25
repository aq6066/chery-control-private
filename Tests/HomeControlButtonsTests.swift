import XCTest
@testable import CheryCore

final class HomeControlButtonsTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "HomeControlButtonsTests")
        defaults.removePersistentDomain(forName: "HomeControlButtonsTests")
    }

    func testDefaultWhenNeverSaved() {
        XCTAssertEqual(HomeControlButtonStore.load(defaults: defaults),
                       HomeControlButton.defaultButtons)
    }

    func testSaveLoadRoundTripOrder() {
        let buttons: [HomeControlButton] = [.location, .bluetoothUnlock, .airOn]
        HomeControlButtonStore.save(buttons, defaults: defaults)
        XCTAssertEqual(HomeControlButtonStore.load(defaults: defaults), buttons)
    }

    func testEmptyRespected() {
        HomeControlButtonStore.save([], defaults: defaults)
        XCTAssertEqual(HomeControlButtonStore.load(defaults: defaults), [])
    }

    func testUnknownAndDuplicatesDropped() {
        defaults.set(["location", "bogus", "location", "findCar"],
                     forKey: HomeControlButtonStore.defaultsKey)
        XCTAssertEqual(HomeControlButtonStore.load(defaults: defaults), [.location, .findCar])
    }

    func testResetRestoresDefault() {
        HomeControlButtonStore.save([.location], defaults: defaults)
        HomeControlButtonStore.reset(defaults: defaults)
        XCTAssertEqual(HomeControlButtonStore.load(defaults: defaults),
                       HomeControlButton.defaultButtons)
    }
}
