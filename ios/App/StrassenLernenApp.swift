import SwiftUI

@main
struct StrassenLernenApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                VStack(spacing: 16) {
                    Canvas { context, size in
                        var path = Path()
                        path.move(to: CGPoint(x: 20, y: size.height * 0.7))
                        path.addLine(to: CGPoint(x: size.width * 0.5, y: size.height * 0.3))
                        path.addLine(to: CGPoint(x: size.width - 20, y: size.height * 0.5))
                        context.stroke(path, with: .color(.orange), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                    }
                    .frame(height: 240)
                    Text("Pipeline-Test").accessibilityIdentifier("hello")
                }
                .navigationTitle("Straßennamen lernen")
            }
        }
    }
}
