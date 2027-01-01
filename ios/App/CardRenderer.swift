import UIKit

enum CardSheetLayout: String, CaseIterable, Identifiable {
    case duplex, fold
    var id: String { rawValue }
    var title: String {
        self == .duplex ? "Beidseitig drucken (an der langen Kante wenden)" : "Einseitig drucken, in der Mitte falten"
    }
}

/// Draws the flash cards as an A4 PDF: front = map with the street highlighted, back = its name.
enum CardRenderer {
    static let pt: CGFloat = 72 / 25.4 // points per millimetre
    static let page = CGRect(x: 0, y: 0, width: 210 * pt, height: 297 * pt)
    static let cardSize = CGSize(width: CardLayout.cardWidthMM * pt, height: CardLayout.cardHeightMM * pt)

    static func pdf(area: Area, layout: CardSheetLayout, withLabels: Bool, withNumbers: Bool) -> Data {
        let geometry = MapGeometry(streets: area.activeStreets)
        let cards = CardLayout.cards(geometry: geometry, numbers: area.numbers, withLabels: withLabels, withNumbers: withNumbers)
        let overview = geometry.bounds.insetBy(dx: -max(geometry.bounds.width, geometry.bounds.height) * 0.04,
                                               dy: -max(geometry.bounds.width, geometry.bounds.height) * 0.04)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Karteikarten \(area.name)"]
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: format)

        func slot(_ index: Int) -> CGRect {
            CGRect(x: CGFloat(index % 2) * cardSize.width, y: CGFloat(index / 2) * cardSize.height,
                   width: cardSize.width, height: cardSize.height)
        }

        return renderer.pdfData { context in
            let cg = context.cgContext
            if layout == .fold {
                for start in stride(from: 0, to: cards.count, by: 4) {
                    context.beginPage()
                    for (row, card) in cards[start..<min(start + 4, cards.count)].enumerated() {
                        front(card, geometry: geometry, overview: overview, in: slot(row * 2), cg: cg)
                        back(card.street.name, in: slot(row * 2 + 1), cg: cg)
                    }
                }
            } else {
                for start in stride(from: 0, to: cards.count, by: 8) {
                    let chunk = Array(cards[start..<min(start + 8, cards.count)])
                    context.beginPage()
                    for (i, card) in chunk.enumerated() {
                        front(card, geometry: geometry, overview: overview, in: slot(i), cg: cg)
                    }
                    context.beginPage()
                    // Columns are swapped so that backs line up with their fronts when flipped on the long edge.
                    for (i, card) in chunk.enumerated() {
                        back(card.street.name, in: slot(i % 2 == 0 ? i + 1 : i - 1), cg: cg)
                    }
                }
            }
            if cards.isEmpty { context.beginPage() }
        }
    }

    private static func cutMarks(_ rect: CGRect, cg: CGContext) {
        cg.saveGState()
        cg.setStrokeColor(UIColor(white: 0.6, alpha: 1).cgColor)
        cg.setLineWidth(0.5)
        cg.setLineDash(phase: 0, lengths: [3, 3])
        cg.stroke(rect)
        cg.restoreGState()
    }

    private static func strokeStreets(_ items: [MapGeometry.Item], visible: CGRect, color: UIColor, width: CGFloat, cg: CGContext) {
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(width)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        for item in items where item.rect.insetBy(dx: -1, dy: -1).intersects(visible) {
            for line in item.lines where line.count > 1 {
                cg.addLines(between: line)
            }
        }
        cg.strokePath()
    }

    /// Draws with a transform that maps the metre rectangle `world` onto `target` (aspect fit).
    private static func withMap(_ world: CGRect, in target: CGRect, cg: CGContext, draw: (_ scale: CGFloat) -> Void) {
        let scale = min(target.width / world.width, target.height / world.height)
        cg.saveGState()
        cg.clip(to: target)
        cg.translateBy(x: target.midX, y: target.midY)
        cg.scaleBy(x: scale, y: scale)
        cg.translateBy(x: -world.midX, y: -world.midY)
        draw(scale)
        cg.restoreGState()
    }

    private static func front(_ card: CardLayout.Card, geometry: MapGeometry, overview: CGRect, in rect: CGRect, cg: CGContext) {
        let grey = UIColor(red: 0.60, green: 0.64, blue: 0.68, alpha: 1)
        let red = UIColor(red: 0.88, green: 0.19, blue: 0.19, alpha: 1)
        let ink = UIColor(red: 0.12, green: 0.16, blue: 0.20, alpha: 1)
        let own = geometry.items.filter { $0.street.name == card.street.name }
        let others = geometry.items.filter { $0.street.name != card.street.name }

        withMap(card.frame.rect, in: rect, cg: cg) { scale in
            strokeStreets(others, visible: card.frame.rect, color: grey, width: 0.9 * pt / scale, cg: cg)
            strokeStreets(own, visible: card.frame.rect, color: red, width: 1.9 * pt / scale, cg: cg)
            for label in card.labels {
                cg.saveGState()
                cg.translateBy(x: label.center.x, y: label.center.y)
                cg.rotate(by: label.angle)
                text(label.text, font: .systemFont(ofSize: label.fontSize, weight: .medium), color: ink, halo: label.fontSize * 0.28, center: .zero)
                cg.restoreGState()
            }
            for badge in card.badges {
                let box = CGRect(x: badge.center.x - badge.size.width / 2, y: badge.center.y - badge.size.height / 2,
                                 width: badge.size.width, height: badge.size.height)
                let path = UIBezierPath(roundedRect: box, cornerRadius: badge.size.height * 0.25)
                cg.setFillColor((badge.odd ? UIColor.white : ink).cgColor)
                cg.setStrokeColor(ink.cgColor)
                cg.setLineWidth(badge.fontSize * 0.12)
                cg.addPath(path.cgPath)
                cg.drawPath(using: .fillStroke)
                text(String(badge.number), font: .systemFont(ofSize: badge.fontSize, weight: .bold),
                     color: badge.odd ? ink : .white, halo: 0, center: badge.center)
            }
        }

        // Overview map in the top right corner.
        let inset = CGRect(x: rect.maxX - 32 * pt, y: rect.minY + 2 * pt, width: 30 * pt, height: 22 * pt)
        cg.setFillColor(UIColor.white.cgColor)
        cg.fill(inset)
        withMap(overview, in: inset, cg: cg) { scale in
            strokeStreets(others, visible: overview, color: grey, width: 0.2 * pt / scale, cg: cg)
            strokeStreets(own, visible: overview, color: red, width: 0.5 * pt / scale, cg: cg)
            let radius = max(overview.width, overview.height) * 0.04
            cg.setStrokeColor(red.cgColor)
            cg.setLineWidth(0.35 * pt / scale)
            cg.strokeEllipse(in: CGRect(x: card.frame.center.x - radius, y: card.frame.center.y - radius, width: 2 * radius, height: 2 * radius))
        }
        cg.setStrokeColor(UIColor.darkGray.cgColor)
        cg.setLineWidth(0.7)
        cg.stroke(inset)

        text("N ↑", font: .systemFont(ofSize: 7), color: .darkGray, halo: 0, center: CGPoint(x: rect.minX + 5.5 * pt, y: rect.minY + 3.5 * pt))
        if card.frame.hasKey { key(in: rect, ink: ink, cg: cg) }
        cutMarks(rect, cg: cg)
    }

    /// Small key explaining the light (odd) and dark (even) badges.
    private static func key(in rect: CGRect, ink: UIColor, cg: CGContext) {
        let y = rect.maxY - 3.6 * pt
        var x = rect.minX + 2.5 * pt
        cg.setFillColor(UIColor.white.cgColor)
        cg.fill(CGRect(x: rect.minX + 1.5 * pt, y: y - 2.3 * pt, width: 33 * pt, height: 4.6 * pt))
        for (number, odd, word) in [("1", true, "ungerade"), ("2", false, "gerade")] {
            let box = CGRect(x: x, y: y - 1.7 * pt, width: 3.4 * pt, height: 3.4 * pt)
            cg.setFillColor((odd ? UIColor.white : ink).cgColor)
            cg.setStrokeColor(ink.cgColor)
            cg.setLineWidth(0.6)
            cg.addPath(UIBezierPath(roundedRect: box, cornerRadius: 2).cgPath)
            cg.drawPath(using: .fillStroke)
            text(number, font: .systemFont(ofSize: 6.5, weight: .bold), color: odd ? ink : .white, halo: 0, center: CGPoint(x: box.midX, y: box.midY))
            let label = NSAttributedString(string: word, attributes: [.font: UIFont.systemFont(ofSize: 6.5), .foregroundColor: UIColor.darkGray])
            label.draw(at: CGPoint(x: box.maxX + 1 * pt, y: y - label.size().height / 2))
            x = box.maxX + 1 * pt + label.size().width + 2.5 * pt
        }
    }

    private static func back(_ name: String, in rect: CGRect, cg: CGContext) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        style.hyphenationFactor = 1
        let string = NSAttributedString(string: name, attributes: [
            .font: UIFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: UIColor.black, .paragraphStyle: style,
        ])
        let box = rect.insetBy(dx: 8 * pt, dy: 6 * pt)
        let height = string.boundingRect(with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin], context: nil).height
        string.draw(with: CGRect(x: box.minX, y: box.midY - height / 2, width: box.width, height: height),
                    options: [.usesLineFragmentOrigin], context: nil)
        cutMarks(rect, cg: cg)
    }

    /// Centred text, optionally with a white halo so it stays readable on top of lines.
    private static func text(_ string: String, font: UIFont, color: UIColor, halo: CGFloat, center: CGPoint) {
        let plain = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        let size = plain.size()
        let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        if halo > 0 {
            // A positive stroke width (in percent of the font size) draws the outline only.
            NSAttributedString(string: string, attributes: [
                .font: font, .strokeColor: UIColor.white, .strokeWidth: halo / font.pointSize * 100 * 2,
            ]).draw(at: origin)
        }
        plain.draw(at: origin)
    }
}
