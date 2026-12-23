import Foundation

/// Display-only cache. It contains no account tokens or command journal.
/// Shown immediately on launch (marked as cached) while the cloud refresh
/// runs, so the home page never flashes the empty "—" snapshot.
public struct HomeStateCache {
    private struct Tyre: Codable { var id: String; var title: String; var pressure: Double?; var temperature: Double?; var warning: Bool? }
    private struct Closure: Codable { var id: String; var title: String; var kind: String; var state: String }
    private struct Window: Codable { var position: String; var state: String; var raw: String }
    private struct Record: Codable {
        var vin: String; var name: String; var platform: String; var powertrain: String
        var range: String; var fuel: String; var mileage: String; var average: String
        var battery: String; var electricRange: String; var updated: String
        // Optional so caches written by older builds still decode.
        var locked: Bool?; var engine: Bool?; var air: Bool?; var windowState: String?
        var tyres: [Tyre]?; var closures: [Closure]?; var windows: [Window]?
    }
    private let url: URL
    public init(provider: String, directory: URL? = nil) {
        let directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        url = directory.appendingPathComponent("home-state-" + provider + ".json")
    }
    public func save(car: Vehicle, snapshot: VehicleSnapshot) {
        let r = Record(vin: car.vin, name: car.cloudName, platform: car.platform, powertrain: car.powertrain,
            range: snapshot.rangeKm, fuel: snapshot.fuelPercent, mileage: snapshot.odometerKm,
            average: snapshot.averageFuelConsumption, battery: snapshot.batteryPercent,
            electricRange: snapshot.electricRangeKm, updated: snapshot.updatedAt,
            locked: snapshot.isLocked, engine: snapshot.isEngineRunning, air: snapshot.isAirOn,
            windowState: snapshot.windowState,
            tyres: snapshot.tyres.map { Tyre(id: $0.id, title: $0.title, pressure: $0.pressureKPa, temperature: $0.temperatureCelsius, warning: $0.warning) },
            closures: snapshot.closureReadings.map { Closure(id: $0.id, title: $0.title, kind: $0.kind.rawValue, state: $0.state.rawValue) },
            windows: snapshot.windowReadings.map { Window(position: $0.position.rawValue, state: Self.windowStateName($0.state), raw: $0.rawValue) })
        guard let data = try? JSONEncoder().encode(r) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    public func load() -> (Vehicle, VehicleSnapshot)? {
        guard let data = try? Data(contentsOf: url), data.count < 65536,
              let r = try? JSONDecoder().decode(Record.self, from: data),
              var car = try? Vehicle(vin: r.vin, name: r.name, platform: r.platform) else { return nil }
        car.powertrain = r.powertrain
        var s = VehicleSnapshot.empty
        s.rangeKm = r.range; s.fuelPercent = r.fuel; s.odometerKm = r.mileage
        s.averageFuelConsumption = r.average; s.batteryPercent = r.battery; s.electricRangeKm = r.electricRange
        s.updatedAt = r.updated; s.freshnessNotice = "上次缓存 · 当前状态尚未确认，以刷新结果为准"
        s.isLocked = r.locked; s.isEngineRunning = r.engine; s.isAirOn = r.air; s.windowState = r.windowState
        s.tyres = (r.tyres ?? []).map { var t = TyreReading(id: $0.id, title: $0.title, pressureKPa: $0.pressure, temperatureCelsius: $0.temperature); t.warning = $0.warning; return t }
        s.closureReadings = (r.closures ?? []).compactMap { c in
            guard let kind = VehicleClosureReading.Kind(rawValue: c.kind),
                  let state = VehicleClosureReading.State(rawValue: c.state) else { return nil }
            return VehicleClosureReading(id: c.id, title: c.title, kind: kind, state: state)
        }
        s.windowReadings = (r.windows ?? []).compactMap { w in
            guard let position = VehicleWindowReading.Position(rawValue: w.position) else { return nil }
            return VehicleWindowReading(position: position, state: Self.windowState(w.state), rawValue: w.raw)
        }
        return (car, s)
    }
    public func clear() { try? FileManager.default.removeItem(at: url) }
    private static func windowStateName(_ state: VehicleWindowReading.State) -> String {
        switch state { case .closed: return "closed"; case .notClosed: return "notClosed"; case .open: return "open"; case .vent: return "vent"; case .unknown: return "unknown" }
    }
    private static func windowState(_ name: String) -> VehicleWindowReading.State {
        switch name { case "closed": return .closed; case "notClosed": return .notClosed; case "open": return .open; case "vent": return .vent; default: return .unknown }
    }
}
