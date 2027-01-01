import CoreImage.CIFilterBuiltins
import SwiftUI

/// Ranking list; the own row is highlighted and always shown.
struct BoardView: View {
    let players: [Challenge.Player]
    var me: String?
    var limit = 8

    var body: some View {
        var rows = Array(players.prefix(limit))
        if let mine = players.first(where: { $0.id == me }), !rows.contains(mine) { rows.append(mine) }
        return VStack(spacing: 4) {
            ForEach(rows) { player in
                HStack(spacing: 10) {
                    Text("\(player.rank).").bold().frame(minWidth: 28, alignment: .leading)
                    Text(player.nick).lineLimit(1)
                    Spacer()
                    Text("\(player.score)").monospacedDigit()
                }
                .fontWeight(player.id == me ? .semibold : .regular)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(player.id == me ? Color.brand.opacity(0.15) : Color.panel,
                            in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

/// A QR code, drawn crisp at any size.
struct QRCodeView: View {
    let text: String

    var body: some View {
        if let image = QRCodeView.image(text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(8)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("QR-Code zum Beitreten")
                .accessibilityIdentifier("qr")
        }
    }

    static func image(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
