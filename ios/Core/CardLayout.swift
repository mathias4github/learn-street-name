import CoreGraphics
import Foundation

/// Layout of the printable flash cards: which part of the map a card shows, where the names of
/// the surrounding streets go and where the house number badges sit. All coordinates are metres.
enum CardLayout {
    static let cardWidthMM: CGFloat = 105 // A7 landscape: 8 cards per A4 page
    static let cardHeightMM: CGFloat = 74.25
    static let minHalfWidth: CGFloat = 220 // metres of context around short streets
    static let fontMM: CGFloat = 2.3
    static let insetMM = CGSize(width: 34, height: 26) // overview map, top right
    static let keyMM = CGSize(width: 36, height: 6) // odd/even key, bottom left
    static let endReach: CGFloat = 60 // metres around a street end in which a house counts as standing there

    struct Label: Equatable {
        var text: String
        var center: CGPoint
        var angle: CGFloat
        var fontSize: CGFloat
    }

    struct Badge: Equatable {
        var number: Int
        var odd: Bool
        var center: CGPoint
        var size: CGSize
        var fontSize: CGFloat
    }

    /// The map section of one card and its scale.
    struct Frame {
        var center: CGPoint
        var halfW: CGFloat
        var halfH: CGFloat
        var hasKey = false

        var mm: CGFloat { 2 * halfW / cardWidthMM } // metres per printed millimetre
        var fontSize: CGFloat { fontMM * mm }
        var step: CGFloat { fontSize / 2 }
        var rect: CGRect { CGRect(x: center.x - halfW, y: center.y - halfH, width: 2 * halfW, height: 2 * halfH) }

        /// Inside the card, clear of its edge, the overview map and the key.
        func inView(_ p: CGPoint) -> Bool {
            let edge = 1.5 * mm
            guard abs(p.x - center.x) < halfW - edge, abs(p.y - center.y) < halfH - edge else { return false }
            if p.x > center.x + halfW - insetMM.width * mm, p.y < center.y - halfH + insetMM.height * mm { return false }
            if hasKey, p.x < center.x - halfW + keyMM.width * mm, p.y > center.y + halfH - keyMM.height * mm { return false }
            return true
        }
    }

    struct Card {
        var street: Street
        var frame: Frame
        var labels: [Label]
        var badges: [Badge]
    }

    /// All cards of an area, in the order of `geometry.items`.
    static func cards(geometry: MapGeometry, numbers: [String: [House]], withLabels: Bool, withNumbers: Bool) -> [Card] {
        let runs = geometry.items.map { (name: $0.street.name, runs: chain($0.lines)) }
        return geometry.items.enumerated().map { index, item in
            let houses = withNumbers
                ? (numbers[item.street.name] ?? []).map { (label: $0.label, point: geometry.projector($0.coord)) }
                : []
            var frame = frame(for: item.rect)
            frame.hasKey = !houses.isEmpty
            var (badges, taken) = self.badges(houses: houses, runs: runs[index].runs, frame: frame)
            if badges.isEmpty { frame.hasKey = false }
            let labels = withLabels ? self.labels(streets: runs, own: item.street.name, frame: frame, taken: &taken) : []
            return Card(street: item.street, frame: frame, labels: labels, badges: badges)
        }
    }

    static func frame(for rect: CGRect) -> Frame {
        let ratio = cardWidthMM / cardHeightMM
        let halfW = max(minHalfWidth, rect.width / 2 * 1.3, rect.height / 2 * 1.3 * ratio)
        return Frame(center: CGPoint(x: rect.midX, y: rect.midY), halfW: halfW, halfH: halfW / ratio)
    }

    // MARK: Geometry helpers

    private static func close(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.5 && abs(a.y - b.y) < 0.5 }

    /// Join ways of one street that share end points, so labels get long stretches to sit on.
    static func chain(_ lines: [[CGPoint]]) -> [[CGPoint]] {
        var rest = lines.filter { !$0.isEmpty }
        var out: [[CGPoint]] = []
        while var current = rest.popLast() {
            var grown = true
            while grown {
                grown = false
                for (i, line) in rest.enumerated() {
                    if close(current[current.count - 1], line[0]) {
                        current += line.dropFirst()
                    } else if close(current[current.count - 1], line[line.count - 1]) {
                        current += line.reversed().dropFirst()
                    } else if close(current[0], line[line.count - 1]) {
                        current = line + current.dropFirst()
                    } else if close(current[0], line[0]) {
                        current = line.reversed() + current.dropFirst()
                    } else {
                        continue
                    }
                    rest.remove(at: i)
                    grown = true
                    break
                }
            }
            out.append(current)
        }
        return out
    }

    /// Points every `step` metres along a polyline.
    static func resample(_ line: [CGPoint], step: CGFloat) -> [CGPoint] {
        guard let first = line.first, step > 0 else { return line }
        var points = [first]
        var carry: CGFloat = 0
        for i in line.indices.dropFirst() {
            let a = line[i - 1]
            let b = line[i]
            let length = hypot(b.x - a.x, b.y - a.y)
            var d = step - carry
            while d <= length {
                points.append(CGPoint(x: a.x + (b.x - a.x) * d / length, y: a.y + (b.y - a.y) * d / length))
                d += step
            }
            carry = (carry + length).truncatingRemainder(dividingBy: step)
        }
        return points
    }

    private static func near(_ points: [CGPoint], _ others: [CGPoint], _ distance: CGFloat) -> Bool {
        points.contains { p in
            others.contains { o in abs(p.x - o.x) < distance && abs(p.y - o.y) < distance && hypot(p.x - o.x, p.y - o.y) < distance }
        }
    }

    /// End points of a street's polylines that do not touch any other part of the same street.
    static func streetEnds(_ runs: [[CGPoint]]) -> [CGPoint] {
        var ends: [CGPoint] = []
        for (r, run) in runs.enumerated() {
            guard run.count >= 2, !close(run[0], run[run.count - 1]) else { continue } // a closed loop has no ends
            for end in [run[0], run[run.count - 1]] {
                let touches = runs.enumerated().contains { o, other in o != r && other.contains { close($0, end) } }
                if !touches { ends.append(end) }
            }
        }
        return ends
    }

    /// Leading digits of a house number such as "12a".
    private static func leadingInt(_ label: String) -> Int? {
        Int(String(label.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }))
    }

    // MARK: House numbers

    /// First and last house number of each side – plus the numbers at every end if the street
    /// branches – as badges right beside the street on the side where that house stands.
    static func badges(houses: [(label: String, point: CGPoint)], runs: [[CGPoint]], frame: Frame) -> (badges: [Badge], taken: [CGPoint]) {
        struct HouseNumber { var n: Int; var point: CGPoint; var odd: Bool }
        let size = frame.fontSize * 0.95
        let offset = 2.7 * frame.mm
        let lines = runs.map { resample($0, step: frame.step) }.filter { $0.count > 1 }

        var all: [HouseNumber] = []
        for house in houses {
            guard let n = leadingInt(house.label), n >= 1 else { continue }
            if let i = all.firstIndex(where: { $0.n == n }) {
                if house.label == String(n) { all[i].point = house.point } // prefer "12" over "12a"
            } else {
                all.append(HouseNumber(n: n, point: house.point, odd: n % 2 == 1))
            }
        }
        all.sort { $0.n < $1.n }

        var picked: [HouseNumber] = []
        func pick(_ house: HouseNumber) {
            if !picked.contains(where: { $0.n == house.n }) { picked.append(house) }
        }
        for odd in [true, false] {
            let side = all.filter { $0.odd == odd }
            if let first = side.first, let last = side.last {
                pick(first)
                pick(last)
            }
        }
        let tips = streetEnds(runs)
        if tips.count > 2 {
            for tip in tips {
                for odd in [true, false] {
                    let nearest = all.filter { $0.odd == odd && hypot($0.point.x - tip.x, $0.point.y - tip.y) < endReach }
                        .min { hypot($0.point.x - tip.x, $0.point.y - tip.y) < hypot($1.point.x - tip.x, $1.point.y - tip.y) }
                    if let nearest { pick(nearest) }
                }
            }
        }

        var badges: [Badge] = []
        var taken: [CGPoint] = []
        for house in picked {
            // The spot on the street closest to the house tells us where along and on which side it is.
            var best: (distance: CGFloat, line: Int, index: Int)?
            for (l, line) in lines.enumerated() {
                for (i, p) in line.enumerated() {
                    let distance = hypot(house.point.x - p.x, house.point.y - p.y)
                    if best == nil || distance < best!.distance { best = (distance, l, i) }
                }
            }
            guard let best else { continue }
            let line = lines[best.line]
            func left(_ i: Int) -> CGPoint {
                let a = line[max(0, i - 1)]
                let b = line[min(line.count - 1, i + 1)]
                let length = max(hypot(b.x - a.x, b.y - a.y), 0.0001)
                return CGPoint(x: -(b.y - a.y) / length, y: (b.x - a.x) / length)
            }
            let normal = left(best.index)
            let anchor = line[best.index]
            let sign: CGFloat = (house.point.x - anchor.x) * normal.x + (house.point.y - anchor.y) * normal.y < 0 ? -1 : 1
            let width = (CGFloat(String(house.n).count) * 0.62 + 0.7) * size
            // If the best spot is occupied or off the card, slide along the street to the nearest free one.
            var shift = 0
            while abs(shift) < line.count {
                let i = best.index + shift
                shift = shift <= 0 ? -shift + 1 : -shift
                guard i >= 0, i < line.count else { continue }
                let n = left(i)
                let center = CGPoint(x: line[i].x + n.x * sign * offset, y: line[i].y + n.y * sign * offset)
                let box = [CGPoint(x: center.x - width / 2, y: center.y), center, CGPoint(x: center.x + width / 2, y: center.y)]
                if !box.allSatisfy(frame.inView) || near(box, taken, size * 1.5) { continue }
                taken += box
                badges.append(Badge(number: house.n, odd: house.odd, center: center,
                                    size: CGSize(width: width, height: size * 1.45), fontSize: size))
                break
            }
        }
        return (badges, taken)
    }

    // MARK: Street names

    /// Name labels for the streets around the asked one. Each label is a straight piece of text laid
    /// along its street; spots that would run off the card, into the overview map, over the asked
    /// street or over another label are skipped.
    static func labels(streets: [(name: String, runs: [[CGPoint]])], own: String, frame: Frame, taken: inout [CGPoint]) -> [Label] {
        let fontSize = frame.fontSize
        let step = frame.step
        let ownPoints = streets.filter { $0.name == own }.flatMap { $0.runs.flatMap { resample($0, step: step) } }
            .filter { frame.rect.insetBy(dx: -fontSize, dy: -fontSize).contains($0) }
        let visible = frame.rect.insetBy(dx: -step, dy: -step)
        var labels: [Label] = []

        for street in streets where street.name != own {
            let width = CGFloat(street.name.count) * fontSize * 0.52
            let half = Int((width / 2 / step).rounded(.up))
            // Stretches of this street that lie inside the card, longest first.
            var pieces: [[CGPoint]] = []
            for line in street.runs {
                guard line.contains(where: { visible.contains($0) }) || crosses(line, visible) else { continue }
                var run: [CGPoint] = []
                for point in resample(line, step: step) {
                    if frame.inView(point) {
                        run.append(point)
                    } else {
                        if CGFloat(run.count) * step >= width * 0.7 { pieces.append(run) }
                        run = []
                    }
                }
                if CGFloat(run.count) * step >= width * 0.7 { pieces.append(run) }
            }
            pieces.sort { $0.count > $1.count }

            search: for piece in pieces {
                for fraction in [0.5, 0.35, 0.65, 0.2, 0.8] {
                    let i = Int((Double(piece.count - 1) * fraction).rounded())
                    let a = piece[max(0, i - half)]
                    let b = piece[min(piece.count - 1, i + half)]
                    var angle = atan2(b.y - a.y, b.x - a.x)
                    if cos(angle) < 0 { angle += .pi } // keep the text upright
                    let mid = piece[i]
                    var box: [CGPoint] = []
                    var t = -width / 2
                    while t <= width / 2 {
                        box.append(CGPoint(x: mid.x + cos(angle) * t, y: mid.y + sin(angle) * t))
                        t += step
                    }
                    if !box.allSatisfy(frame.inView) || near(box, ownPoints, fontSize * 0.9) || near(box, taken, fontSize * 1.15) { continue }
                    taken += box
                    labels.append(Label(text: street.name, center: mid, angle: angle, fontSize: fontSize))
                    break search
                }
            }
        }
        return labels
    }

    /// Cheap test whether a polyline might pass through a rectangle without having a vertex in it.
    private static func crosses(_ line: [CGPoint], _ rect: CGRect) -> Bool {
        var box = CGRect.null
        for p in line { box = box.union(CGRect(origin: p, size: .zero)) }
        return box.intersects(rect)
    }
}
