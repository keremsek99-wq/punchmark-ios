import SwiftUI
import UIKit
import ImageIO

enum CaptureTool: String, CaseIterable {
    case arrow = "Arrow"
    case ellipse = "Ellipse"
    case pen = "Pen"

    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .ellipse: return "oval"
        case .pen: return "pencil.tip"
        }
    }
}

/// Store marks as fractions of the displayed image so preview, rotation and
/// final JPEG use identical geometry. Dragging outside stops at the edge.
struct CaptureMark {
    let tool: CaptureTool
    let points: [CGPoint]

    static func point(_ p: CGPoint, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(x: min(1, max(0, p.x / size.width)), y: min(1, max(0, p.y / size.height)))
    }

    func path(in size: CGSize) -> CGPath? {
        guard size.width > 0, size.height > 0, points.count > 1 else { return nil }
        let actual = points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard let start = actual.first, let end = actual.last else { return nil }
        let path = CGMutablePath()
        let dx = end.x - start.x
        let dy = end.y - start.y
        let minimum = max(size.width, size.height) * 0.006
        switch tool {
        case .pen:
            guard actual.contains(where: { hypot($0.x - start.x, $0.y - start.y) >= minimum }) else { return nil }
            path.addLines(between: actual)
        case .ellipse:
            guard abs(dx) >= minimum, abs(dy) >= minimum else { return nil }
            path.addEllipse(in: CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                                       width: abs(dx), height: abs(dy)))
        case .arrow:
            let length = hypot(dx, dy)
            guard length >= minimum * 2 else { return nil }
            let head = min(length * 0.42, max(size.width, size.height) * 0.065)
            let x = dx * head / length
            let y = dy * head / length
            path.move(to: start)
            path.addLine(to: end)
            path.move(to: CGPoint(x: end.x - x + y * 0.56, y: end.y - y - x * 0.56))
            path.addLine(to: end)
            path.addLine(to: CGPoint(x: end.x - x - y * 0.56, y: end.y - y + x * 0.56))
        }
        return path
    }
}

enum PhotoFailure: LocalizedError {
    case unavailable
    var errorDescription: String? { "The photo couldn’t be loaded. Choose a different photo or download it to your device." }
}

enum PhotoCodec {
    static func shrink(_ bytes: Data) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85) else {
            throw PhotoFailure.unavailable
        }
        return jpeg
    }

    static func encode(_ image: UIImage, marks: [CaptureMark] = []) throws -> Data {
        let size = image.size
        guard size.width > 0, size.height > 0 else { throw PhotoFailure.unavailable }
        let scale = min(1, 1600 / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let output = UIGraphicsImageRenderer(size: target, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: target))
            paint(marks, on: context.cgContext, size: target)
        }
        guard let bytes = output.jpegData(compressionQuality: 0.85) else { throw PhotoFailure.unavailable }
        return bytes
    }

    static func paint(_ marks: [CaptureMark], on ctx: CGContext, size: CGSize) {
        let paths = marks.compactMap { $0.path(in: size) }
        guard !paths.isEmpty else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for pass in 0...1 {
            let color = pass == 0 ? UIColor.white.withAlphaComponent(0.85) :
                UIColor(red: 0.94, green: 0.10, blue: 0.10, alpha: 1)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(max(size.width, size.height) * (pass == 0 ? 0.014 : 0.009))
            for path in paths {
                ctx.addPath(path)
                ctx.strokePath()
            }
        }
    }
}

struct CaptureMarkup: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    let replace: (Data) -> Void
    let remove: () -> Void
    @State private var marks: [CaptureMark] = []
    @State private var tool: CaptureTool = .arrow
    @State private var drag: [CGPoint] = []
    @State private var confirmRemove = false
    @State private var confirmDiscard = false
    @State private var trouble: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Markup tool", selection: $tool) {
                    ForEach(CaptureTool.allCases, id: \.self) { mode in
                        Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                    }
                }.pickerStyle(.segmented).padding(.horizontal)
                Spacer(minLength: 0)
                Image(uiImage: image).resizable().scaledToFit().overlay { drawingLayer }
                Spacer(minLength: 0)
                Text("Drag to mark the photo. Done merges marks into this copy.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal)
                HStack {
                    Button("Undo", systemImage: "arrow.uturn.backward") {
                        if !marks.isEmpty { marks.removeLast() }
                    }.disabled(marks.isEmpty)
                    Spacer()
                    Button("Remove", systemImage: "trash", role: .destructive) { confirmRemove = true }
                }.padding(.horizontal, 22).padding(.bottom, 16)
            }
            .navigationTitle("Photo markup").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if marks.isEmpty { dismiss() } else { confirmDiscard = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        do {
                            if !marks.isEmpty { replace(try PhotoCodec.encode(image, marks: marks)) }
                            dismiss()
                        } catch { trouble = error.localizedDescription }
                    }
                }
            }
            .interactiveDismissDisabled(!marks.isEmpty)
            .confirmationDialog("Remove this photo?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { remove(); dismiss() }
            }
            .confirmationDialog("Discard the new marks?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard marks", role: .destructive) { dismiss() }
            }.problem($trouble)
        }
    }

    private var drawingLayer: some View {
        GeometryReader { reader in
            Canvas { context, size in
                let preview = CaptureMark(tool: tool, points: drag)
                context.withCGContext { cg in PhotoCodec.paint(marks + [preview], on: cg, size: size) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { move in
                    let point = CaptureMark.point(move.location, in: reader.size)
                    let start = CaptureMark.point(move.startLocation, in: reader.size)
                    if tool == .pen && !drag.isEmpty { drag.append(point) }
                    else { drag = [start, point] }
                }
                .onEnded { move in
                    let start = CaptureMark.point(move.startLocation, in: reader.size)
                    let point = CaptureMark.point(move.location, in: reader.size)
                    let points = tool == .pen && !drag.isEmpty ? drag + [point] : [start, point]
                    let mark = CaptureMark(tool: tool, points: points)
                    if mark.path(in: reader.size) != nil { marks.append(mark) }
                    drag = []
                })
        }
    }
}
