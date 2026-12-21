import SwiftUI
import PDFKit

enum ReportError: LocalizedError {
    case unreadableLogo, noFindings, previewFailed
    var errorDescription: String? {
        switch self {
        case .unreadableLogo: return "Choose a readable image for the logo."
        case .noFindings: return "Choose at least one finding for this report."
        case .previewFailed: return "The PDF could not be opened. Check available storage, then try again."
        }
    }
}

/// Keep a separate temporary folder for each immutable preview.
/// The signed bytes are removed when SwiftUI releases the preview.
final class ReportPreviewFile: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let label: String
    let count: Int
    private let directory: URL

    init(_ report: InspectionPDF) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PunchMark-" + UUID().uuidString, isDirectory: true)
        let destination = folder.appendingPathComponent("PunchMark-inspection.pdf")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        do {
            try report.render(to: destination)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                                   ofItemAtPath: destination.path)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        self.directory = folder
        self.url = destination
        self.label = report.scope
        self.count = report.rows.count
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

struct ReportPreview: View {
    let file: ReportPreviewFile
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text(file.label).font(.subheadline.bold())
                    Spacer()
                    Text("\(file.count) selected").font(.subheadline).foregroundStyle(.secondary)
                }.padding()
                if let document {
                    ReadReport(document: document)
                    ShareLink(item: file.url) {
                        Label("Share PDF · \(document.pageCount) " + (document.pageCount == 1 ? "page" : "pages"),
                              systemImage: "square.and.arrow.up")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Color.signal, in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(Color.steel)
                    }.padding()
                } else if failed {
                    ContentUnavailableView("Preview unavailable", systemImage: "doc.badge.ellipsis",
                                           description: Text(ReportError.previewFailed.localizedDescription))
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("PDF preview").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                guard let pdf = PDFDocument(url: file.url), pdf.pageCount > 0 else {
                    failed = true
                    return
                }
                document = pdf
            }
        }
    }
}

private struct ReadReport: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.document = document
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}

struct ReportInk: View {
    let lines: [[CGPoint]]
    var body: some View {
        Canvas { context, size in
            for line in lines {
                var path = Path()
                for (index, point) in line.enumerated() {
                    let xy = CGPoint(x: point.x * size.width, y: point.y * size.height)
                    if index == 0 { path.move(to: xy) }
                    else { path.addLine(to: xy) }
                }
                context.stroke(path, with: .color(Color.steel),
                               style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

struct ReportSigner: View {
    var accept: ([[CGPoint]]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [[CGPoint]] = []
    @State private var drawing: [CGPoint] = []
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("Sign with your finger").font(.title2.bold())
                Text("This mark appears on the first page of the next PDF only.")
                    .font(.callout).foregroundStyle(.secondary)
                GeometryReader { proxy in
                    ReportInk(lines: lines + [drawing])
                        .background(Color.white)
                        .overlay { RoundedRectangle(cornerRadius: 10).stroke(.quaternary) }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { gesture in
                                let x = min(1, max(0, gesture.location.x / max(proxy.size.width, 1)))
                                let y = min(1, max(0, gesture.location.y / max(proxy.size.height, 1)))
                                drawing.append(CGPoint(x: x, y: y))
                            }
                            .onEnded { _ in
                                if drawing.count > 1 { lines.append(drawing) }
                                drawing.removeAll()
                            })
                }.aspectRatio(3.0, contentMode: .fit)
                HStack {
                    Button("Undo", systemImage: "arrow.uturn.backward") { _ = lines.popLast() }
                    Spacer()
                    Button("Clear", role: .destructive) { lines.removeAll() }
                }.disabled(lines.isEmpty)
                Spacer()
            }
            .padding(20)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use signature") { accept(lines); dismiss() }
                        .disabled(lines.isEmpty || !drawing.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(!lines.isEmpty)
    }
}
