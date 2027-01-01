import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    static let brand = Color(hex: 0x1c4e80)
    #if os(tvOS)
    static let panel = Color.white.opacity(0.12)
    #else
    static let panel = Color(.secondarySystemBackground)
    #endif
    // The learning map is drawn like a city map: light streets with a darker outline on a tinted ground.
    static let mapBackground = Color(hex: 0xe9ede6)
    static let mapBase = Color.white
    static let mapCasing = Color(hex: 0xb9c0c7)
    static let mapMain = Color(hex: 0xfce8a6)
    static let mapMainCasing = Color(hex: 0xc9a741)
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

/// A large, full-width button used for answers and primary actions.
struct BigButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 30)
            .padding(.vertical, 12)
            .padding(.horizontal, 10)
            .background(prominent ? Color.brand : Color.panel, in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
