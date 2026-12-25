import XCTest
import CheryVehicleSDK
@testable import CheryCore

final class VehiclePermissionProfileTests: XCTestCase {
    private func car(_ powertrain: String = "fuel", platform: String = "zhiyun") throws -> Vehicle {
        var value = try Vehicle(vin: "LVTDB21B7TD123456", name: "Test", platform: platform)
        value.powertrain = powertrain
        return value
    }
    private func permissions(open: String, close: String, trunk: String = "1") -> JSON {
        .object(["authoriy": .object(["children": .array([
            .object(["id": .string("2"), "state": .string("1"), "children": .array([
                .object(["id": .string("205"), "state": .string("1"), "children": .array([
                    .object(["id": .string("20502"), "state": .string(trunk)])])]),
                .object(["id": .string("207"), "state": .string("1"), "children": .array([
                    .object(["id": .string("20701"), "state": .string(open)]),
                    .object(["id": .string("20702"), "state": .string(close)])])])])])])])])
    }
    func testMissingPermissionsDoNotExposeZhiyunControls() throws {
        let vehicle = try car()
        for action in ["zhiyun:trunkUnlock", "zhiyun:electricTailgateOpen", "zhiyun:electricTailgateClose", "zhiyun:sunroofOpen", "basic:tailgateClose"] {
            XCTAssertFalse(VehiclePermissionProfile().allows(action, vehicle: vehicle), action)
        }
        // 远程开尾门入口在权限未返回时保留，发送前由智云服务层校验服务端权限。
        XCTAssertTrue(VehiclePermissionProfile().allows("basic:tailgateOpen", vehicle: vehicle))
    }
    func testUnlockDoesNotGrantPoweredTailgate() throws {
        let vehicle = try car()
        let profile = VehiclePermissionProfile(body: permissions(open: "0", close: "0"), vehicle: vehicle)
        XCTAssertTrue(profile.allows("zhiyun:trunkUnlock", vehicle: vehicle))
        XCTAssertTrue(profile.allows("basic:tailgateOpen", vehicle: vehicle))
        XCTAssertFalse(profile.allows("zhiyun:electricTailgateOpen", vehicle: vehicle))
        XCTAssertFalse(profile.allows("basic:tailgateClose", vehicle: vehicle))
    }
    func testOpenAndClosePermissionsAreIndependent() throws {
        let vehicle = try car()
        let profile = VehiclePermissionProfile(body: permissions(open: "1", close: "0", trunk: "0"), vehicle: vehicle)
        XCTAssertTrue(profile.allows("zhiyun:electricTailgateOpen", vehicle: vehicle))
        XCTAssertFalse(profile.allows("zhiyun:electricTailgateClose", vehicle: vehicle))
        XCTAssertFalse(profile.allows("zhiyun:trunkUnlock", vehicle: vehicle))
    }
    func testRemoteTailgateOpenChannelCompatibility() throws {
        // 智云：开尾门放行（服务层按权限选电动开尾门/后备箱解锁），关尾门不开放。
        XCTAssertTrue(ControlLibrary.allows("basic:tailgateOpen", vehicle: try car()))
        XCTAssertFalse(ControlLibrary.allows("basic:tailgateClose", vehicle: try car()))
        // 奇瑞 NTSP/DTSP/STSP 与捷途 STSP：controlTailgate / tailgate controlType=1 真实下发。
        for platform in ["0", "1", "2", "jetour"] {
            XCTAssertTrue(ControlLibrary.allows("basic:tailgateOpen", vehicle: try car(platform: platform)), platform)
        }
        // QQ 无尾门动作、捷途 NTSP 只读：入口隐藏。
        XCTAssertFalse(ControlLibrary.allows("basic:tailgateOpen", vehicle: try car(platform: "qq")))
        XCTAssertFalse(ControlLibrary.allows("basic:tailgateOpen", vehicle: try car(platform: "jetour_ntsp")))
        // 全部功能分类：车门与车窗。
        XCTAssertEqual(ControlCategory.category(for: "basic:tailgateOpen"), .body)
    }
    func testHybridAndElectricHomePreferClimateButKeepHybridEngineCapability() throws {
        XCTAssertTrue(try car("hybrid").prefersClimateHomeControl)
        XCTAssertTrue(try car("electric").prefersClimateHomeControl)
        XCTAssertFalse(try car("fuel").prefersClimateHomeControl)
        XCTAssertTrue(ControlLibrary.allows("basic:engineStart", vehicle: try car("hybrid")))
        XCTAssertFalse(ControlLibrary.allows("basic:engineStart", vehicle: try car("electric")))
    }
}
