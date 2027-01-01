import SwiftUI

/// Streets projected to metres, ready for drawing and hit testing.
struct MapGeometry {
    struct Item {
        let street: Street
        let lines: [[CGPoint]]
        let rect: CGRect
    }

    let projector: Projector
    let items: [Item]
    let bounds: CGRect

    init(streets: [Street]) {
        let box = streets.map(\.bbox).reduce(nil as BBox?) { $0?.union($1) ?? $1 }
            ?? BBox(south: 0, west: 0, north: 0, east: 0)
        let proj = Projector(center: box.center)
        projector = proj
        items = streets.map { street in
            let lines = street.lines.map { $0.map { proj($0) } }
            return Item(street: street, lines: lines, rect: MapGeometry.rect(of: lines))
        }
        bounds = items.map(\.rect).reduce(CGRect.null) { $0.union($1) }
    }

    private static func rect(of lines: [[CGPoint]]) -> CGRect {
        var rect = CGRect.null
        for p in lines.joined() { rect = rect.union(CGRect(origin: p, size: .zero)) }
        return rect
    }

    func rect(of names: some Sequence<String>) -> CGRect {
        let wanted = Set(names)
        return items.filter { wanted.contains($0.street.name) }.map(\.rect).reduce(CGRect.null) { $0.union($1) }
    }
}

/// Pan and zoom state of a map. World units are metres, screen units points.
final class MapCamera: ObservableObject {
    @Published var center = CGPoint.zero
    @Published var scale: CGFloat = 0.1
    private var pending: (rect: CGRect, padding: CGFloat, maxScale: CGFloat)?

    var size = CGSize.zero {
        didSet {
            if let request = pending, size.width > 0, size != oldValue {
                fit(request.rect, padding: request.padding, maxScale: request.maxScale)
            }
        }
    }

    /// Shows the given rectangle completely. Remembered until the view has a size.
    func fit(_ rect: CGRect, padding: CGFloat = 16, maxScale: CGFloat = 3) {
        guard !rect.isNull else { return }
        pending = (rect, padding, maxScale)
        guard size.width > 2 * padding, size.height > 2 * padding else { return }
        let fitted = min((size.width - 2 * padding) / max(rect.width, 1),
                         (size.height - 2 * padding) / max(rect.height, 1), maxScale)
        scale = fitted
        center = CGPoint(x: rect.midX, y: rect.midY)
    }

    func userMoved() { pending = nil }
}

struct MapStyle {
    var color: Color
    var width: CGFloat
}

/// A label-free street map drawn from the street geometry itself.
@MainActor
struct StreetMap: View {
    let geometry: MapGeometry
    @ObservedObject var camera: MapCamera
    var highlights: [String: MapStyle] = [:]
    var baseColors: [String: Color] = [:]
    var onTap: ((Street?) -> Void)?

    @State private var dragStart: CGPoint?
    @State private var zoomStart: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let center = camera.center
            let scale = camera.scale
            Canvas { context, size in
                func screen(_ p: CGPoint) -> CGPoint {
                    CGPoint(x: (p.x - center.x) * scale + size.width / 2, y: (p.y - center.y) * scale + size.height / 2)
                }
                let visible = CGRect(x: center.x - size.width / 2 / scale, y: center.y - size.height / 2 / scale,
                                     width: size.width / scale, height: size.height / scale).insetBy(dx: -20, dy: -20)
                func path(_ item: MapGeometry.Item) -> Path {
                    var path = Path()
                    for line in item.lines {
                        guard let first = line.first else { continue }
                        path.move(to: screen(first))
                        for p in line.dropFirst() { path.addLine(to: screen(p)) }
                    }
                    return path
                }
                func stroke(_ path: Path, _ color: Color, _ width: CGFloat) {
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                }
                // Streets grow a little when zoomed in, like on a printed city map.
                let zoom = min(max(scale / 0.6, 0.75), 2.2)
                let items = geometry.items.filter { $0.rect.intersects(visible) }
                let paths = items.map(path)

                // 1. outlines, 2. fills (minor roads first), 3. highlighted streets on top.
                for (item, path) in zip(items, paths) where highlights[item.street.name] == nil {
                    stroke(path, item.street.isMainRoad ? .mapMainCasing : .mapCasing, (item.street.isMainRoad ? 7 : 4.5) * zoom + 2)
                }
                for main in [false, true] {
                    for (item, path) in zip(items, paths) where highlights[item.street.name] == nil && item.street.isMainRoad == main {
                        stroke(path, baseColors[item.street.name] ?? (main ? .mapMain : .mapBase), (main ? 7 : 4.5) * zoom)
                    }
                }
                for (item, path) in zip(items, paths) {
                    guard let style = highlights[item.street.name] else { continue }
                    stroke(path, .white, style.width * zoom + 4)
                    stroke(path, style.color, style.width * zoom)
                }
            }
            .background(Color.mapBackground)
            #if !os(tvOS)
            .contentShape(Rectangle())
            .gesture(dragGesture.simultaneously(with: zoomGesture))
            .onTapGesture(coordinateSpace: .local) { location in
                onTap?(pick(location, size: geo.size))
            }
            #endif
            .onAppear { camera.size = geo.size }
            .onChange(of: geo.size) { _, newSize in camera.size = newSize }
        }
        .accessibilityIdentifier("map")
    }

    #if !os(tvOS)
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                if dragStart == nil { dragStart = camera.center; camera.userMoved() }
                guard let start = dragStart else { return }
                camera.center = CGPoint(x: start.x - value.translation.width / camera.scale,
                                        y: start.y - value.translation.height / camera.scale)
            }
            .onEnded { _ in dragStart = nil }
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if zoomStart == nil { zoomStart = camera.scale; camera.userMoved() }
                guard let start = zoomStart else { return }
                camera.scale = min(max(start * value.magnification, 0.005), 12)
            }
            .onEnded { _ in zoomStart = nil }
    }
    #endif

    /// Street closest to a tap, within a finger-sized tolerance.
    private func pick(_ location: CGPoint, size: CGSize) -> Street? {
        let world = CGPoint(x: (location.x - size.width / 2) / camera.scale + camera.center.x,
                            y: (location.y - size.height / 2) / camera.scale + camera.center.y)
        var best: Street?
        var bestDistance = 30 / camera.scale
        for item in geometry.items {
            let distance = Geo.distToLines(world, item.lines)
            if distance < bestDistance {
                bestDistance = distance
                best = item.street
            }
        }
        return best
    }
}
