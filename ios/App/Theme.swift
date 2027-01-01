import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    static let brand = Color(hex: 0x1c4e80)
    static let mapBackground = Color(hex: 0xfbfbf9)
    static let mapBase = Color(hex: 0x8a94a3)
    static let mapMain = Color(hex: 0x5a6472)
    static let ask = Color(hex: 0xe8590c)
    static let right = Color(hex: 0x2b8a3e)
    static let wrong = Color(hex: 0xe03131)

    /// Colour of a Leitner box: new, unsure, in progress, learned.
    static func box(_ box: Int) -> Color {
        [Color(hex: 0xadb5bd), .wrong, Color(hex: 0xf08c00), Color(hex: 0xf08c00), .right, .right][min(max(box, 0), 5)]
    }
}

/// Learning progress as a segmented bar, one segment per Leitner box.
struct ProgressBar: View {
    let stats: SRSStats

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(0..<stats.boxes.count, id: \.self) { box in
                    Color.box(box)
                        .frame(width: stats.total > 0 ? geo.size.width * CGFloat(stats.boxes[box]) / CGFloat(stats.total) : 0)
                }
            }
        }
        .frame(height: 8)
        .background(Color(hex: 0xd5dbe1))
        .clipShape(Capsule())
    }
}

enum StreetView {
    /// Opens Google Street View at the given place (Maps app or browser).
    static func url(_ c: Coord) -> URL {
        URL(string: "https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=\(c.lat),\(c.lon)")!
    }
}
