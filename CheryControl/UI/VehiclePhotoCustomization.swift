import CoreImage
import PhotosUI
import SwiftUI
#if canImport(Vision)
import Vision
#endif

struct TyreAnchorPoint: Codable, Equatable {
    var x: Double
    var y: Double

    static func defaultPoint(for id: String) -> TyreAnchorPoint {
        switch id {
        case "backLeft": return TyreAnchorPoint(x: 0.16, y: 0.19)
        case "frontLeft": return TyreAnchorPoint(x: 0.78, y: 0.19)
        case "backRight": return TyreAnchorPoint(x: 0.16, y: 0.84)
        case "frontRight": return TyreAnchorPoint(x: 0.62, y: 0.84)
        default: return TyreAnchorPoint(x: 0.50, y: 0.50)
        }
    }
}

@MainActor
final class VehiclePhotoStore: ObservableObject {
    static let shared = VehiclePhotoStore()

    @Published private(set) var revision = 0

    private let defaults = UserDefaults.standard
    private var cutoutCache: [String: UIImage] = [:]

    private init() {}

    func customImage(for vin: String) -> UIImage? {
        guard !vin.isEmpty, let url = imageURL(for: vin),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    /// Returns a theme-adaptive transparent-background cutout of the user's custom vehicle photo
    /// so a single uploaded photo blends seamlessly into both Light and Dark themes.
    func adaptiveCustomImage(for vin: String) -> UIImage? {
        guard !vin.isEmpty else { return nil }
        if let cached = cutoutCache[vin] { return cached }
        if let cutoutURL = cutoutImageURL(for: vin),
           let data = try? Data(contentsOf: cutoutURL),
           let img = UIImage(data: data) {
            cutoutCache[vin] = img
            return img
        }
        guard let original = customImage(for: vin) else { return nil }
        let processed = Self.removeStudioBackground(from: original) ?? original
        if let cutoutURL = cutoutImageURL(for: vin), let png = processed.pngData() {
            try? png.write(to: cutoutURL, options: .atomic)
        }
        cutoutCache[vin] = processed
        return processed
    }

    func saveCustomImage(_ data: Data, for vin: String) {
        guard !vin.isEmpty, let url = imageURL(for: vin),
              let image = UIImage(data: data),
              let png = image.pngData() else { return }
        try? png.write(to: url, options: .atomic)
        if let cutoutURL = cutoutImageURL(for: vin) {
            try? FileManager.default.removeItem(at: cutoutURL)
        }
        cutoutCache.removeValue(forKey: vin)
        if let processed = Self.removeStudioBackground(from: image),
           let cutoutURL = cutoutImageURL(for: vin),
           let cutoutPng = processed.pngData() {
            try? cutoutPng.write(to: cutoutURL, options: .atomic)
            cutoutCache[vin] = processed
        }
        revision += 1
    }

    func removeCustomImage(for vin: String) {
        guard !vin.isEmpty, let url = imageURL(for: vin) else { return }
        try? FileManager.default.removeItem(at: url)
        if let cutoutURL = cutoutImageURL(for: vin) {
            try? FileManager.default.removeItem(at: cutoutURL)
        }
        cutoutCache.removeValue(forKey: vin)
        revision += 1
    }

    func anchor(for tyreID: String, vin: String) -> TyreAnchorPoint {
        let map = loadAnchors(for: vin)
        return map[tyreID] ?? .defaultPoint(for: tyreID)
    }

    func setAnchor(_ point: TyreAnchorPoint, for tyreID: String, vin: String) {
        guard !vin.isEmpty else { return }
        var map = loadAnchors(for: vin)
        map[tyreID] = TyreAnchorPoint(
            x: min(max(point.x, 0.08), 0.92),
            y: min(max(point.y, 0.10), 0.90)
        )
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: anchorsKey(for: vin))
        }
        revision += 1
    }

    func resetAnchors(for vin: String) {
        guard !vin.isEmpty else { return }
        defaults.removeObject(forKey: anchorsKey(for: vin))
        revision += 1
    }

    private func loadAnchors(for vin: String) -> [String: TyreAnchorPoint] {
        guard !vin.isEmpty,
              let data = defaults.data(forKey: anchorsKey(for: vin)),
              let decoded = try? JSONDecoder().decode([String: TyreAnchorPoint].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func anchorsKey(for vin: String) -> String {
        "chery.tyreAnchors.v1.\(vin)"
    }

    private func imageURL(for vin: String) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("vehicle_photo_\(vin).png")
    }

    private func cutoutImageURL(for vin: String) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("vehicle_photo_cutout_\(vin).png")
    }

    /// Removes solid/studio backgrounds or extracts the foreground car subject into a transparent PNG.
    private static func removeStudioBackground(from image: UIImage) -> UIImage? {
        guard let cgImage = normalizedCGImage(from: image) else { return nil }
        if hasTransparentCorners(cgImage) { return UIImage(cgImage: cgImage) }

        #if canImport(Vision)
        if #available(iOS 17.0, *) {
            let ciInput = CIImage(cgImage: cgImage)
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(ciImage: ciInput, options: [:])
            if (try? handler.perform([request])) != nil,
               let result = request.results?.first,
               let maskBuffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler) {
                let maskImage = CIImage(cvPixelBuffer: maskBuffer)
                let clearBg = CIImage(color: .clear).cropped(to: ciInput.extent)
                let blend = CIFilter(name: "CIBlendWithMask", parameters: [
                    kCIInputImageKey: ciInput,
                    kCIInputBackgroundImageKey: clearBg,
                    kCIInputMaskImageKey: maskImage
                ])
                let ciContext = CIContext()
                if let output = blend?.outputImage,
                   let maskedCG = ciContext.createCGImage(output, from: ciInput.extent) {
                    return UIImage(cgImage: maskedCG)
                }
            }
        }
        #endif

        return floodFillRemoveBorderBackground(cgImage)
    }

    private static func normalizedCGImage(from image: UIImage) -> CGImage? {
        let maxSide: CGFloat = 1280
        let scale = min(1, maxSide / max(image.size.width, image.size.height, 1))
        let targetSize = CGSize(width: max(1, (image.size.width * scale).rounded()),
                                height: max(1, (image.size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return rendered.cgImage
    }

    private static func hasTransparentCorners(_ cgImage: CGImage) -> Bool {
        let w = cgImage.width, h = cgImage.height
        guard w >= 4, h >= 4 else { return false }
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        let corners = [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)]
        let transparentCount = corners.filter { bytes[($0.1 * w + $0.0) * 4 + 3] < 20 }.count
        return transparentCount >= 3
    }

    /// Fallback for uniform studio backgrounds (e.g. #222428, #EEF1F5, white/black) when Vision isn't available.
    private static func floodFillRemoveBorderBackground(_ cgImage: CGImage) -> UIImage? {
        let w = cgImage.width, h = cgImage.height
        guard w >= 8, h >= 8 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        let samples = [(2, 2), (w - 3, 2), (2, h - 3), (w - 3, h - 3)]
        let avgR = samples.reduce(0) { $0 + Int(bytes[($1.1 * w + $1.0) * 4]) } / samples.count
        let avgG = samples.reduce(0) { $0 + Int(bytes[($1.1 * w + $1.0) * 4 + 1]) } / samples.count
        let avgB = samples.reduce(0) { $0 + Int(bytes[($1.1 * w + $1.0) * 4 + 2]) } / samples.count

        // Only apply flood-fill if the 4 corners share a consistent studio background color
        let consistent = samples.allSatisfy { pt in
            let o = (pt.1 * w + pt.0) * 4
            let d = abs(Int(bytes[o]) - avgR) + abs(Int(bytes[o + 1]) - avgG) + abs(Int(bytes[o + 2]) - avgB)
            return d < 55
        }
        guard consistent else { return nil }

        var visited = [Bool](repeating: false, count: w * h)
        var queue = [Int]()
        queue.reserveCapacity(w * 4)
        for x in 0..<w {
            queue.append(x)
            queue.append((h - 1) * w + x)
        }
        for y in 1..<(h - 1) {
            queue.append(y * w)
            queue.append(y * w + (w - 1))
        }

        var head = 0
        while head < queue.count {
            let idx = queue[head]; head += 1
            if visited[idx] { continue }
            visited[idx] = true
            let o = idx * 4
            let dist = abs(Int(bytes[o]) - avgR) + abs(Int(bytes[o + 1]) - avgG) + abs(Int(bytes[o + 2]) - avgB)
            if dist < 48 {
                bytes[o] = 0; bytes[o + 1] = 0; bytes[o + 2] = 0; bytes[o + 3] = 0
                let x = idx % w, y = idx / w
                if x > 0 && !visited[idx - 1] { queue.append(idx - 1) }
                if x + 1 < w && !visited[idx + 1] { queue.append(idx + 1) }
                if y > 0 && !visited[idx - w] { queue.append(idx - w) }
                if y + 1 < h && !visited[idx + w] { queue.append(idx + w) }
            } else if dist < 84 {
                let alpha = Double(dist - 48) / 36.0
                bytes[o] = UInt8(Double(bytes[o]) * alpha)
                bytes[o + 1] = UInt8(Double(bytes[o + 1]) * alpha)
                bytes[o + 2] = UInt8(Double(bytes[o + 2]) * alpha)
                bytes[o + 3] = UInt8(Double(bytes[o + 3]) * alpha)
            }
        }
        guard let outCG = ctx.makeImage() else { return nil }
        return UIImage(cgImage: outCG)
    }
}

// MARK: - Interactive Photo & Tire Calibrator View

struct VehiclePhotoCalibratorView: View {
    let vin: String
    let vehicleName: String
    let tyres: [TyreReading]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var photoStore = VehiclePhotoStore.shared
    @State private var selectedItem: PhotosPickerItem?

    private let tyreOrder: [(String, String)] = [
        ("frontLeft", "左前"),
        ("frontRight", "右前"),
        ("backLeft", "左后"),
        ("backRight", "右后"),
    ]

    var body: some View {
        let theme = StudioTheme(scheme: colorScheme)
        NavigationStack {
            ZStack {
                theme.background.ignoresSafeArea()

                VStack(spacing: 20) {
                    Text("直接拖动四个胎压标签到车辆对应轮子位置")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        .padding(.top, 8)

                    // Interactive Stage
                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height

                        ZStack {
                            vehicleImageView(theme: theme)
                                .frame(maxWidth: w * 0.92, maxHeight: h * 0.92)

                            ForEach(tyreOrder, id: \.0) { id, title in
                                let reading = tyres.first { $0.id == id }
                                let anchor = photoStore.anchor(for: id, vin: vin)
                                DraggableTyrePin(
                                    title: title,
                                    pressure: reading?.pressureText(unit: .bar) ?? "2.4",
                                    theme: theme
                                )
                                .position(x: anchor.x * w, y: anchor.y * h)
                                .gesture(
                                    DragGesture()
                                        .onChanged { value in
                                            let nx = value.location.x / max(w, 1)
                                            let ny = value.location.y / max(h, 1)
                                            photoStore.setAnchor(TyreAnchorPoint(x: nx, y: ny), for: id, vin: vin)
                                        }
                                )
                            }
                        }
                        .frame(width: w, height: h)
                    }
                    .frame(height: 250)
                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(theme.borderGradient, lineWidth: 1))
                    .padding(.horizontal, 18)

                    // Actions
                    VStack(spacing: 12) {
                        PhotosPicker(selection: $selectedItem, matching: .images) {
                            Label("从相册选择车辆图片（支持透明 PNG）", systemImage: "photo.on.rectangle")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(theme.accent, in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(theme.isDark ? .black : .white)
                        }

                        HStack(spacing: 12) {
                            Button {
                                photoStore.resetAnchors(for: vin)
                            } label: {
                                Text("重置胎压位置")
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.borderGradient, lineWidth: 1))
                            }

                            if photoStore.customImage(for: vin) != nil {
                                Button(role: .destructive) {
                                    photoStore.removeCustomImage(for: vin)
                                } label: {
                                    Text("恢复默认车图")
                                        .font(.subheadline.weight(.medium))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(theme.dockSurface, in: RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.borderGradient, lineWidth: 1))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)

                    Spacer()
                }
            }
            .navigationTitle("\(vehicleName) · 车图与胎压")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onChange(of: selectedItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        photoStore.saveCustomImage(data, for: vin)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func vehicleImageView(theme: StudioTheme) -> some View {
        if let custom = photoStore.customImage(for: vin) {
            Image(uiImage: custom)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 14))
        } else {
            Image(theme.carImageName)
                .resizable()
                .scaledToFit()
        }
    }
}

private struct DraggableTyrePin: View {
    let title: String
    let pressure: String
    let theme: StudioTheme

    var body: some View {
        VStack(spacing: 1) {
            Text("\(pressure) bar")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(theme.primaryText)
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(theme.accent)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.accent, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
    }
}
