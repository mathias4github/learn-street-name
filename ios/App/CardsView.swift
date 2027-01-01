import PDFKit
import SwiftUI

@MainActor
struct CardsView: View {
    let area: Area
    @State private var layout = CardSheetLayout.duplex
    @State private var withLabels = true
    @State private var withNumbers = true
    @State private var file: URL?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Layout", selection: $layout) {
                    ForEach(CardSheetLayout.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Umliegende Straßennamen", isOn: $withLabels)
                Toggle("Hausnummern", isOn: $withNumbers)
                    .disabled(area.numbers.isEmpty)
            }
            .scrollDisabled(true)
            .frame(height: 215)
            if let file {
                PDFPreview(url: file).accessibilityIdentifier("pdf")
            } else {
                Spacer()
            }
        }
        .navigationTitle("Karteikarten")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let file {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: file) { Label("Teilen", systemImage: "square.and.arrow.up") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { printFile(file) } label: { Label("Drucken", systemImage: "printer") }
                }
            }
        }
        .task(id: "\(layout.rawValue)\(withLabels)\(withNumbers)") { render() }
    }

    private func render() {
        let data = CardRenderer.pdf(area: area, layout: layout, withLabels: withLabels,
                                    withNumbers: withNumbers && !area.numbers.isEmpty)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Karteikarten \(area.name).pdf")
        try? data.write(to: url, options: .atomic)
        file = nil
        file = url
    }

    private func printFile(_ url: URL) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = url.deletingPathExtension().lastPathComponent
        info.duplex = layout == .duplex ? .longEdge : .none
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true)
    }
}

private struct PDFPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        view.document = PDFDocument(url: url)
    }
}
