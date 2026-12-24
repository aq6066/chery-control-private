import Foundation
import XCTest
@testable import CheryWidgetStore

final class WidgetStoreTests: XCTestCase {
    func testWidgetMustBeConfiguredAndCannotFallBackToAnotherVehicle() {
        let a = WidgetVehicleRecord(id: "LVTDEMA1234567890", name: "A", platform: "0")
        let b = WidgetVehicleRecord(id: "LVTDEMA1234567891", name: "B", platform: "1")
        var cache = WidgetCache(vehicles: [a, b], loggedIn: true)
        XCTAssertNil(cache.vehicle(id: nil)); XCTAssertNil(cache.vehicle(id: "missing"))
        XCTAssertEqual(cache.vehicle(id: b.id), b)
        cache.loggedIn = false; XCTAssertNil(cache.vehicle(id: a.id))
    }
    func testSharedSnapshotMessagesAndLogoutContainNoCredentialSlots() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WidgetStore(directory: dir)
        let a = WidgetVehicleRecord(id: "LVTDEMA1234567890", name: "测试", platform: "1")
        store.update { $0 = WidgetCache(vehicles: [a], loggedIn: true) }
        store.setMessage("已受理，尚未确认", vehicleID: a.id)
        XCTAssertEqual(store.load().vehicle(id: a.id)?.message, "已受理，尚未确认")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("widget-cache.json"))) as! [String: Any]
        XCTAssertEqual(Set(json.keys), ["vehicles", "loggedIn", "message"])
        let record = (json["vehicles"] as! [[String: Any]])[0]
        XCTAssertEqual(Set(record.keys), ["id", "name", "platform", "range", "fuel", "reportTime", "message"])
        store.update { $0 = WidgetCache() }
        XCTAssertFalse(store.load().loggedIn); XCTAssertTrue(store.load().vehicles.isEmpty)
    }
    func testUnavailableContainerAndCorruptCacheFailClosed() throws {
        XCTAssertFalse(WidgetStore().available) // macOS tests have no configured App Group.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not-json".utf8).write(to: dir.appendingPathComponent("widget-cache.json"))
        XCTAssertFalse(WidgetStore(directory: dir).load().loggedIn)
    }
    func testSelectionReportsMissingLoggedOutEmptyAndCorruptCaches() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WidgetStore(directory: dir)
        XCTAssertTrue(store.available)
        XCTAssertThrowsError(try store.selectionVehicles())
        XCTAssertTrue(store.update { $0 = WidgetCache() })
        XCTAssertThrowsError(try store.selectionVehicles())
        XCTAssertTrue(store.update { $0.loggedIn = true })
        XCTAssertThrowsError(try store.selectionVehicles())
        let car = WidgetVehicleRecord(id: "LVTDEMA1234567890", name: "测试", platform: "1")
        XCTAssertTrue(store.update { $0.vehicles = [car] })
        XCTAssertEqual(try store.selectionVehicles(), [car])
        try Data("invalid".utf8).write(to: dir.appendingPathComponent("widget-cache.json"))
        XCTAssertThrowsError(try store.selectionVehicles())
    }
    func testContainerPathIsNotEnoughToClaimSharedAccess() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = WidgetStore(directory: file)
        XCTAssertFalse(store.available)
        XCTAssertFalse(store.update { $0.loggedIn = true })
        XCTAssertThrowsError(try store.selectionVehicles())
    }

    func testClosureAlertFieldsRoundTripAndOldCacheStillDecodes() throws {
        var car = WidgetVehicleRecord(id: "LVTDEMA1234567890", name: "测试", platform: "1")
        car.locked = false
        car.engineRunning = true
        car.unclosedDetail = "左前车窗、尾箱未关"
        car.closureUnknown = false
        let decoded = try JSONDecoder().decode(WidgetVehicleRecord.self, from: JSONEncoder().encode(car))
        XCTAssertEqual(decoded, car)
        // Cache written before the closure fields existed has no such keys.
        let old = #"{"id":"LVTDEMA1234567890","name":"测试","platform":"1","range":"269","fuel":"49","locked":true,"reportTime":"2026-12-23 17:28:00","message":""}"#
        let legacy = try JSONDecoder().decode(WidgetVehicleRecord.self, from: Data(old.utf8))
        XCTAssertEqual(legacy.locked, true)
        XCTAssertNil(legacy.engineRunning)
        XCTAssertNil(legacy.unclosedDetail)
        XCTAssertNil(legacy.closureUnknown)
    }
    func testSharedVehicleDefaultsToCurrentAndPinnedChoiceWins() {
        let a = WidgetVehicleRecord(id: "LVTDEMA1234567890", name: "A", platform: "0")
        let b = WidgetVehicleRecord(id: "LVTDEMA1234567891", name: "B", platform: "1")
        var cache = WidgetCache(vehicles: [a, b], loggedIn: true, currentVehicleID: b.id)
        XCTAssertEqual(cache.sharedVehicle(), b)
        cache.settings = WidgetDisplaySettings(vehicleID: a.id, buttons: [])
        XCTAssertEqual(cache.sharedVehicle(), a)
        XCTAssertEqual(cache.displaySettings.buttons, [])
        // Pinned vehicle gone: fall back to current instead of placeholder.
        cache.settings = WidgetDisplaySettings(vehicleID: "missing")
        XCTAssertEqual(cache.sharedVehicle(), b)
        cache.currentVehicleID = nil
        XCTAssertEqual(cache.sharedVehicle(), a)
        cache.loggedIn = false
        XCTAssertNil(cache.sharedVehicle())
    }
    func testDisplaySettingsRoundTripAndOldCacheStillDecodes() throws {
        var cache = WidgetCache(vehicles: [], loggedIn: true, currentVehicleID: "LVTDEMA1234567890")
        cache.settings = WidgetDisplaySettings(
            vehicleID: "LVTDEMA1234567890", buttons: ["lock", "refresh"],
            sticker: "custom", stickerCode: "code",
            standaloneVIN: "LVTDEMA1234567891", standaloneName: "独立",
            standaloneService: "zhiyun", standaloneButtons: ["lock"],
            standaloneSticker: "suv", standaloneStickerCode: "")
        let decoded = try JSONDecoder().decode(WidgetCache.self, from: JSONEncoder().encode(cache))
        XCTAssertEqual(decoded, cache)
        // Cache written before settings/currentVehicleID existed.
        let old = #"{"vehicles":[],"loggedIn":true,"message":"x"}"#
        let legacy = try JSONDecoder().decode(WidgetCache.self, from: Data(old.utf8))
        XCTAssertNil(legacy.settings); XCTAssertNil(legacy.currentVehicleID)
        XCTAssertEqual(legacy.displaySettings, WidgetDisplaySettings())
    }
    func testStandaloneConfigurationNeedsExactVINButNoSharedContainer() {
        XCTAssertEqual(StandaloneWidgetConfiguration.vehicle(vin: "LVTDEMA1234567890", name: "智云", provider: "zhiyun")?.id, "zhiyun:LVTDEMA1234567890")
        XCTAssertNil(StandaloneWidgetConfiguration.vehicle(vin: "LVTDEMA1234567890", name: "车", provider: "unknown"))
        XCTAssertNil(StandaloneWidgetConfiguration.vehicle(vin: "0142", name: "车"))
        XCTAssertNil(StandaloneWidgetConfiguration.vehicle(vin: "LVTDEMA123456789I", name: "车"))
        let car = StandaloneWidgetConfiguration.vehicle(vin: "  lvtdema1234567890\n", name: " 我的艾8 ")
        XCTAssertEqual(car?.id, "LVTDEMA1234567890")
        XCTAssertEqual(car?.name, "我的艾8")
        XCTAssertNil(car?.locked)
        XCTAssertEqual(car?.range, "—")
        XCTAssertEqual(StandaloneWidgetConfiguration.vehicle(vin: "LVTDEMA1234567890", name: " ")?.name, "我的奇瑞")
    }

}
