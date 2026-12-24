#if !WIDGETS_DISABLED
import SwiftUI
import UniformTypeIdentifiers

struct WidgetStickerImportView: View {
    var target: WidgetSettingsTarget = .shared
    @State private var importing = false
    @State private var code = ""
    @State private var message = ""
    var body: some View {
        List {
            Section("车辆贴纸") {
                Text("选择透明 PNG 车图，导入后直接保存为\(target.title)的贴纸，桌面组件随即刷新。")
                Text("仅支持单帧 PNG，文件不超过 512 KB，宽高均不超过 1024 像素。自动缩小至最长边 256 像素；编码后最多 12 KB。推荐横向透明车图。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("从文件导入 PNG") { importing = true }
                if let data = WidgetStickerCode.imageData(code), let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit().frame(height: 120)
                        .frame(maxWidth: .infinity).listRowBackground(Color.black.opacity(0.7))
                    Button("保存为组件贴纸") { saveSticker() }
                }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
        }.navigationTitle("自定义组件贴纸")
            .onAppear {
                if code.isEmpty {
                    let settings = WidgetSettingsStore.load()
                    code = (target == .shared ? settings.stickerCode : settings.standaloneStickerCode) ?? ""
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.png]) { result in
                do {
                    let url = try result.get()
                    let granted = url.startAccessingSecurityScopedResource()
                    defer { if granted { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
                    guard size <= WidgetStickerCode.maxInputBytes else { throw StickerImportError("PNG 文件需小于 512 KB。") }
                    let input = try Data(contentsOf: url)
                    guard input.count <= WidgetStickerCode.maxInputBytes,
                          WidgetStickerCode.validPNG(input, maxDimension: WidgetStickerCode.maxInputDimension),
                          let image = UIImage(data: input) else { throw StickerImportError("请选择单帧 PNG，宽高均不超过 1024 像素。") }
                    var encoded: Data?
                    // Bound both decoded dimensions and intent payload size, retaining transparency.
                    for edge in [256, 192, 128, 96, 64] {
                        let ratio = min(1, CGFloat(edge) / max(image.size.width, image.size.height))
                        let size = CGSize(width: max(1, (image.size.width * ratio).rounded()), height: max(1, (image.size.height * ratio).rounded()))
                        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
                        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
                            image.draw(in: CGRect(origin: .zero, size: size))
                        }
                        if data.count <= WidgetStickerCode.maxBytes { encoded = data; break }
                    }
                    guard let encoded else { throw StickerImportError("图片细节过多，请先简化车图再导入。") }
                    code = WidgetStickerCode.prefix + encoded.base64EncodedString()
                    message = "贴纸已生成（\(encoded.count / 1024) KB）。点击保存后桌面组件随即刷新。"
                } catch {
                    message = error.localizedDescription
                }
            }
    }
    private func saveSticker() {
        WidgetSettingsStore.save { settings in
            if target == .shared {
                settings.sticker = WidgetSticker.custom.rawValue
                settings.stickerCode = code
            } else {
                settings.standaloneSticker = WidgetSticker.custom.rawValue
                settings.standaloneStickerCode = code
            }
        }
        message = "已保存为\(target.title)贴纸。"
    }
}
private struct StickerImportError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

#endif
