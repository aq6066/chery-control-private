import XCTest
@testable import CheryCore

final class VehicleAlertsTests: XCTestCase {
    private func snapshot(locked: Bool?, engine: Bool?) -> VehicleSnapshot {
        VehicleSnapshot(isLocked: locked, isEngineRunning: engine,
                        fuelPercent: "50", rangeKm: "300", odometerKm: "1000",
                        updatedAt: "2026-12-24 20:00:00")
    }

    func testUnlockedAndEngineActive() {
        let result = VehicleAlerts.evaluate(snapshot: snapshot(locked: false, engine: true),
                                            batteryVoltage: nil, batteryVoltageUpdatedAt: nil)
        XCTAssertEqual(result.active.map(\.kind), [.unlocked, .engineRunning])
        XCTAssertTrue(result.recovered.isEmpty)
    }

    func testLockedAndStoppedRecovered() {
        var state = snapshot(locked: true, engine: false)
        state.closureReadings = [
            .init(id: "frontLeftWindow", title: "左前车窗", kind: .window, state: .closed),
            .init(id: "trunk", title: "尾箱", kind: .trunk, state: .notClosed),
        ]
        let result = VehicleAlerts.evaluate(snapshot: state, batteryVoltage: 12.5,
                                            batteryVoltageUpdatedAt: Date())
        XCTAssertEqual(result.active.map(\.kind), [.trunkOpen])
        XCTAssertTrue(result.recovered.contains(.unlocked))
        XCTAssertTrue(result.recovered.contains(.engineRunning))
        XCTAssertTrue(result.recovered.contains(.windowsOpen))
        XCTAssertTrue(result.recovered.contains(.batteryLow))
    }

    func testUnknownDataNeitherActiveNorRecovered() {
        let result = VehicleAlerts.evaluate(snapshot: .empty, batteryVoltage: nil,
                                            batteryVoltageUpdatedAt: nil)
        XCTAssertTrue(result.active.isEmpty)
        XCTAssertTrue(result.recovered.isEmpty)
    }

    func testTyreLowAndBatteryLow() {
        var state = snapshot(locked: true, engine: false)
        state.tyres = [TyreReading(id: "frontLeft", title: "左前",
                                   pressureKPa: 180, temperatureCelsius: 20)]
        let result = VehicleAlerts.evaluate(snapshot: state, batteryVoltage: 11.8,
                                            batteryVoltageUpdatedAt: Date())
        XCTAssertEqual(result.active.map(\.kind), [.tyreLow, .batteryLow])
    }

    func testStaleVoltageIgnored() {
        let result = VehicleAlerts.evaluate(snapshot: snapshot(locked: true, engine: false),
                                            batteryVoltage: 11.5,
                                            batteryVoltageUpdatedAt: Date().addingTimeInterval(-3600))
        XCTAssertTrue(result.active.isEmpty)
        XCTAssertFalse(result.recovered.contains(.batteryLow))
    }
}
