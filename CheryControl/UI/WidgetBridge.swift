#if !WIDGETS_DISABLED
import Foundation
import WidgetKit

@MainActor enum WidgetBridge {
    static func publish(vehicles: [Vehicle], selected: Vehicle?, snapshot: VehicleSnapshot, loggedIn: Bool) {
        WidgetStore().update { cache in
            guard loggedIn else { cache = WidgetCache(); return }
            let previous = Dictionary(uniqueKeysWithValues: cache.vehicles.map { ($0.id, $0) })
            cache.loggedIn = true; cache.message = "请编辑小组件选择车辆"
            cache.vehicles = vehicles.filter(\.supportsRemoteControl).map { car in
                var record = previous[car.controlID] ?? WidgetVehicleRecord(id: car.controlID, name: car.name, platform: car.platform)
                record.name = car.name; record.platform = car.platform
                if selected?.vin == car.vin { apply(snapshot, to: &record) }
                return record
            }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
    }
    static func snapshot(_ state: VehicleSnapshot, car: Vehicle) {
        WidgetStore().update { cache in
            guard cache.loggedIn, let index = cache.vehicles.firstIndex(where: { $0.id == car.controlID }) else { return }
            apply(state, to: &cache.vehicles[index])
        }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
    }
    private static func apply(_ state: VehicleSnapshot, to record: inout WidgetVehicleRecord) {
        record.range = state.rangeKm; record.fuel = state.fuelPercent
        record.locked = state.isLocked; record.reportTime = state.updatedAt; record.refreshedAt = Date()
    }
}

#endif
