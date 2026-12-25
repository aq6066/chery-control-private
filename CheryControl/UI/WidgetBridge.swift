#if !WIDGETS_DISABLED
import Foundation
import UIKit
import WidgetKit

@MainActor enum WidgetBridge {
    private static var lastImageSyncRevision = -1
    private static var lastImageSyncVINs: Set<String> = []
    static func publish(vehicles: [Vehicle], selected: Vehicle?, snapshot: VehicleSnapshot, loggedIn: Bool) {
        WidgetStore().update { cache in
            // Keep display settings (incl. standalone VIN) across logout;
            // only vehicle state and login flag are cleared.
            guard loggedIn else {
                cache.vehicles = []; cache.loggedIn = false
                cache.currentVehicleID = nil; cache.message = "请先打开 App 登录"
                return
            }
            let previous = Dictionary(uniqueKeysWithValues: cache.vehicles.map { ($0.id, $0) })
            cache.loggedIn = true; cache.message = "请在 App 里刷新车辆列表"
            cache.lastSyncedAt = Date()
            cache.currentVehicleID = selected?.controlID
            cache.vehicles = vehicles.filter(\.supportsRemoteControl).map { car in
                var record = previous[car.controlID] ?? WidgetVehicleRecord(id: car.controlID, name: car.name, platform: car.platform)
                record.name = car.name; record.platform = car.platform
                if selected?.vin == car.vin { apply(snapshot, to: &record) }
                return record
            }
        }
        // Sync the home-page custom car photo (or its absence) so the
        // widget matches the home page; migrates photos saved before
        // sharing existed. Downscaled: widget memory is tight.
        // Image sync re-renders + PNG-encodes on the main actor; only do it
        // when the photo actually changed, not on every snapshot publish.
        let photoRevision = VehiclePhotoStore.shared.revision
        let vins = Set(vehicles.map(\.vin))
        if loggedIn, photoRevision != lastImageSyncRevision || vins != lastImageSyncVINs {
            lastImageSyncRevision = photoRevision; lastImageSyncVINs = vins
            let store = WidgetStore()
            for car in vehicles {
                if let custom = VehiclePhotoStore.shared.adaptiveCustomImage(for: car.vin) {
                    let png = Self.widgetPNG(custom)
                    if store.carImageData(vin: car.vin) != png {
                        store.writeCarImage(png, vin: car.vin)
                    }
                } else if !VehiclePhotoStore.shared.hasCustomImage(for: car.vin) {
                    // nil can also mean "still loading async" — only clear
                    // when the user really has no custom photo.
                    store.writeCarImage(nil, vin: car.vin)
                }
            }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
    }
    private static func widgetPNG(_ image: UIImage) -> Data? {
        let maxWidth: CGFloat = 720
        guard image.size.width > maxWidth else { return image.pngData() }
        let scale = maxWidth / image.size.width
        let size = CGSize(width: maxWidth, height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.pngData()
    }
    static func snapshot(_ state: VehicleSnapshot, car: Vehicle) {
        WidgetStore().update { cache in
            guard cache.loggedIn, let index = cache.vehicles.firstIndex(where: { $0.id == car.controlID }) else { return }
            apply(state, to: &cache.vehicles[index])
            cache.lastSyncedAt = Date()
        }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
    }
    private static func apply(_ state: VehicleSnapshot, to record: inout WidgetVehicleRecord) {
        record.range = state.rangeKm; record.fuel = state.fuelPercent
        record.locked = state.isLocked; record.engineRunning = state.isEngineRunning
        record.reportTime = state.updatedAt; record.refreshedAt = Date()
        // Carry per-door/window/trunk closure state so the widget lock
        // capsule can name the exact part left open, in red.
        let closure = VehicleClosureStatus(snapshot: state)
        record.unclosedDetail = closure.unclosedDetail.isEmpty ? nil : closure.unclosedDetail
        record.closureUnknown = closure.hasUnknown
        // Battery voltage for the lock-screen widget (box-measured).
        record.batteryVoltage = AftermarketBoxKeyService.shared.batteryVoltage
        record.batteryVoltageUpdatedAt = AftermarketBoxKeyService.shared.batteryVoltageUpdatedAt
    }
}

/// In-app widget settings (vehicle/buttons/sticker, standalone VIN):
/// written to the shared cache the static widgets read, then both
/// timelines reload so the desktop updates without long-press editing.
@MainActor enum WidgetSettingsStore {
    static func load() -> WidgetDisplaySettings { WidgetStore().load().displaySettings }
    static func save(_ edit: (inout WidgetDisplaySettings) -> Void) {
        WidgetStore().update { cache in
            var settings = cache.displaySettings
            edit(&settings)
            cache.settings = settings
        }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.standaloneKind)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.lockScreenKind)
    }
}

#endif
