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
                    }.foregroundStyle(tyre.warning == true ? Color.orange : (tyre.pressureKPa == nil ? Color.secondary : themeAccent))
                }.padding(.horizontal, 10)
                    .overlay(alignment: .trailing) { if index < readings.count - 1 && !dynamicType.isAccessibilitySize { Rectangle().fill(.white.opacity(0.10)).frame(width: 1, height: 28) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(tyre.title + "胎压 " + tyre.pressureText(unit: unit) + " " + unit.rawValue + (showTyreTemperature ? "，胎温 " + tyre.temperatureText : ""))
            }
        }.padding(.vertical, embedded ? 0 : 12).background(.white.opacity(embedded ? 0 : 0.055), in: RoundedRectangle(cornerRadius: 18))
    }
}
