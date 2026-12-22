import SwiftUI

struct TyreStatusStrip: View {
    let readings: [TyreReading]
    var embedded = false
    @Environment(\.appAccent) private var themeAccent
    @Environment(\.dynamicTypeSize) private var dynamicType
    @AppStorage("chery.tyrePressureUnit") private var unitRaw = TyrePressureUnit.bar.rawValue
    @AppStorage("chery.showTyreTemperature") private var showTyreTemperature = true
    private var unit: TyrePressureUnit { TyrePressureUnit(rawValue: unitRaw) ?? .bar }
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: dynamicType.isAccessibilitySize ? 2 : 4), spacing: 12) {
            ForEach(Array(readings.enumerated()), id: \.element.id) { index, tyre in
                tyreCell(index: index, tyre: tyre)
            }
        }.padding(.vertical, embedded ? 0 : 12).background(.white.opacity(embedded ? 0 : 0.055), in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private func tyreCell(index: Int, tyre: TyreReading) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 3) {
                Text(tyre.title).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                if showTyreTemperature { Text(tyre.temperatureText).foregroundStyle(.secondary) }
            }.font(dynamicType.isAccessibilitySize ? .caption : .system(size: 9)).lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(tyre.pressureText(unit: unit)).font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                Text(unit.rawValue).font(.system(size: 8)).foregroundStyle(.secondary).fixedSize()
            }.foregroundStyle(pressureColor(for: tyre))
        }.padding(.horizontal, 10)
            .overlay(alignment: .trailing) { if index < readings.count - 1 && !dynamicType.isAccessibilitySize { Rectangle().fill(.white.opacity(0.10)).frame(width: 1, height: 28) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText(for: tyre))
    }

    private func pressureColor(for tyre: TyreReading) -> Color {
        if tyre.warning == true {
            return Color.orange
        }
        if tyre.pressureKPa == nil {
            return Color.secondary
        }
        return themeAccent
    }

    private func accessibilityText(for tyre: TyreReading) -> String {
        var result: String = tyre.title
        result += "胎压 "
        result += tyre.pressureText(unit: unit)
        result += " "
        result += unit.rawValue
        if showTyreTemperature {
            result += "，胎温 "
            result += tyre.temperatureText
        }
        return result
    }
}
