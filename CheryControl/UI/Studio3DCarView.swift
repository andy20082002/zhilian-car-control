import SwiftUI

struct Studio3DCarView: View {
    let car: Vehicle
    let snapshot: VehicleSnapshot
    let vin: String
    let vehicleName: String
    let theme: StudioTheme
    let tyres: [TyreReading]
    let isFlashing: Bool
    let isEngineRunning: Bool
    let isLocked: Bool?
    let updatedAt: String
    var onCustomizeBadges: (() -> Void)? = nil

    @ObservedObject private var photoStore = VehiclePhotoStore.shared
    @ObservedObject private var topLayoutStore = HomeTopLayoutStore.shared
    @AppStorage("chery.tyreUnit") private var tyreUnitRaw = TyrePressureUnit.bar.rawValue
    @AppStorage("chery.showTyreTemperature") private var showTyreTemperature = true
    @State private var dragOffset: CGSize = .zero

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height

                ZStack {
                    Group {
                        if let custom = photoStore.adaptiveCustomImage(for: vin) {
                            Image(uiImage: custom)
                                .resizable()
                                .scaledToFit()
                                .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.16), radius: 14, y: 10)
                        } else {
                            Image(theme.carImageName)
                                .resizable()
                                .scaledToFit()
                                .mask(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0.0),
                                            .init(color: .black, location: 0.14),
                                            .init(color: .black, location: 0.86),
                                            .init(color: .clear, location: 1.0),
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .mask(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0.0),
                                            .init(color: .black, location: 0.10),
                                            .init(color: .black, location: 0.90),
                                            .init(color: .clear, location: 1.0),
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        }
                    }
                    .frame(maxWidth: w * 0.92, maxHeight: h * 0.92)
                    .brightness(isFlashing ? 0.08 : 0)
                    .shadow(
                        color: isEngineRunning ? theme.statusReady.opacity(0.24) : .clear,
                        radius: 24,
                        y: 8
                    )
                    .rotation3DEffect(
                        .degrees(Double(dragOffset.width / 16)),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.65
                    )
                    .rotation3DEffect(
                        .degrees(Double(-dragOffset.height / 24)),
                        axis: (x: 1, y: 0, z: 0),
                        perspective: 0.65
                    )
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                dragOffset = CGSize(
                                    width: min(max(value.translation.width, -90), 90),
                                    height: min(max(value.translation.height, -50), 50)
                                )
                            }
                            .onEnded { _ in
                                withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) {
                                    dragOffset = .zero
                                }
                            }
                    )

                    let unit = TyrePressureUnit(rawValue: tyreUnitRaw) ?? .bar
                    ForEach(topLayoutStore.config.stageBadges.filter(\.enabled)) { badge in
                        let anchor = photoStore.anchor(for: badge.id, vin: vin)
                        let resolved = StageBadgeResolver.resolve(
                            badge: badge,
                            car: car,
                            snapshot: snapshot,
                            tyreUnit: unit,
                            showTyreTemperature: showTyreTemperature,
                            theme: theme
                        )
                        StageMetricBadge(resolved: resolved, theme: theme)
                            .onLongPressGesture(minimumDuration: 0.45) {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                onCustomizeBadges?()
                            }
                            .position(
                                x: anchor.x * w + dragOffset.width * 0.08,
                                y: anchor.y * h + dragOffset.height * 0.06
                            )
                    }
                }
            }
            .frame(maxHeight: 235)

            Text("更新于 \(updatedAt)")
                .font(.system(size: 10))
                .foregroundStyle(theme.tertiaryText)
        }

    }
}

private struct StageMetricBadge: View {
    let resolved: ResolvedStageBadge
    let theme: StudioTheme

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 3) {
                Circle()
                    .fill(resolved.dotColor)
                    .frame(width: 5, height: 5)
                Text(resolved.valueText)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(resolved.isWarning ? theme.statusWarn : theme.primaryText)
                    .lineLimit(1)
                if !resolved.unitText.isEmpty {
                    Text(resolved.unitText)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }
            }
            Text(resolved.subtitleText)
                .font(.system(size: 8.5))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(theme.pillSurface.opacity(theme.isDark ? 0.85 : 0.94), in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(resolved.isWarning ? AnyShapeStyle(theme.statusWarn.opacity(0.6)) : AnyShapeStyle(theme.borderGradient), lineWidth: 0.9)
        )
        .shadow(color: .black.opacity(theme.isDark ? 0.30 : 0.08), radius: 6, y: 2)
    }
}
