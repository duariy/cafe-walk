import CoreLocation
import MapKit

// Works out the walk. The loop is a triangle: start -> café -> turning point -> start.
// The turning point is placed so the sides add up to the distance we want, then Apple Maps
// finds real walking paths between the corners.

struct Cafe: Identifiable {
    let id = UUID()
    let name: String
    let coordinate: CLLocationCoordinate2D
}

struct Walk {
    let path: [CLLocationCoordinate2D]
    let metres: Double
    let metresToCafe: Double
    let repeated: Double // how much of the walk uses the same street twice, from 0 to 1
    let side: Double     // which side of the café the loop goes: 1 or -1
    let sizeUsed: Double // the triangle's size compared with the first guess, a good start for the next walk

    var minutes: Double { metres / LoopPlanner.metresPerMinute }
    var minutesToCafe: Double { metresToCafe / LoopPlanner.metresPerMinute }
    /// How far the walk is from the time you asked for: 0.1 means 10%.
    func off(from wanted: Double) -> Double { abs(minutes - wanted) / wanted }
}

/// A flat grid in metres around one place. The Earth is close to flat over a short walk.
struct Grid {
    struct Point { var x, y: Double }
    let origin: CLLocationCoordinate2D
    private var metresPerLongitude: Double { 111_320 * cos(origin.latitude * .pi / 180) }

    func point(_ c: CLLocationCoordinate2D) -> Point {
        Point(x: (c.longitude - origin.longitude) * metresPerLongitude, y: (c.latitude - origin.latitude) * 111_320)
    }
    func coordinate(_ p: Point) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: origin.latitude + p.y / 111_320, longitude: origin.longitude + p.x / metresPerLongitude)
    }
}

func distance(_ a: Grid.Point, _ b: Grid.Point) -> Double { hypot(a.x - b.x, a.y - b.y) }

struct LoopPlanner {
    typealias Router = (CLLocationCoordinate2D, CLLocationCoordinate2D) async throws -> [CLLocationCoordinate2D]

    static let metresPerMinute = 75.0 // an easy walking pace
    static let streetFactor = 1.3     // streets are roughly this much longer than a straight line
    static let step = 10.0            // paths are measured in 10 metre steps

    var route: Router = LoopPlanner.appleWalkingRoute

    static func perimeter(minutes: Double) -> Double { minutes * metresPerMinute / streetFactor }

    /// Every café Apple Maps lists nearby. Each search returns a limited number, and the
    /// category search sometimes finds nothing in areas that do have cafés, so this combines
    /// a close search, a wider one and a plain text search.
    static func findCafes(near start: CLLocationCoordinate2D) async throws -> [Cafe] {
        async let close = cafes(around: start, radius: 700)
        async let far = cafes(around: start, radius: 1500)
        async let named = cafes(matching: "cafe", around: start, radius: 1500)
        let all = withoutRepeats(try await close + far + named)
        let here = Grid(origin: start)
        guard all.filter({ distance(.init(x: 0, y: 0), here.point($0.coordinate)) < 1000 }).count < 5 else { return all }

        // Few results: look again from four spots around the start.
        async let north = cafes(around: here.coordinate(.init(x: 0, y: 700)), radius: 1000)
        async let south = cafes(around: here.coordinate(.init(x: 0, y: -700)), radius: 1000)
        async let east = cafes(around: here.coordinate(.init(x: 700, y: 0)), radius: 1000)
        async let west = cafes(around: here.coordinate(.init(x: -700, y: 0)), radius: 1000)
        return withoutRepeats(all + (try await north + south + east + west))
    }

    private static func withoutRepeats(_ cafes: [Cafe]) -> [Cafe] {
        var all: [Cafe] = []
        for cafe in cafes {
            let grid = Grid(origin: cafe.coordinate)
            let listed = all.contains { $0.name == cafe.name && distance(grid.point($0.coordinate), grid.point(cafe.coordinate)) < 50 }
            if !listed { all.append(cafe) }
        }
        return all
    }

    /// Whether a café is far enough away to be a walk, but close enough to leave room for a loop.
    static func suits(_ cafe: Cafe, start: CLLocationCoordinate2D, minutes: Double) -> Bool {
        let grid = Grid(origin: start), away = distance(grid.point(start), grid.point(cafe.coordinate))
        return away >= perimeter(minutes: minutes) * 0.1 && away <= perimeter(minutes: minutes) * 0.42
    }

    private static func cafes(around center: CLLocationCoordinate2D, radius: Double) async throws -> [Cafe] {
        let request = MKLocalPointsOfInterestRequest(center: center, radius: radius)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.cafe])
        return try await results(of: MKLocalSearch(request: request))
    }

    private static func cafes(matching text: String, around center: CLLocationCoordinate2D, radius: Double) async throws -> [Cafe] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.region = MKCoordinateRegion(center: center, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.cafe])
        return try await results(of: MKLocalSearch(request: request))
    }

    private static func results(of search: MKLocalSearch) async throws -> [Cafe] {
        do {
            return try await search.start().mapItems.compactMap { item in
                item.name.map { Cafe(name: $0, coordinate: item.placemark.coordinate) }
            }
        } catch let error as MKError where error.code == .placemarkNotFound {
            return [] // Apple reports "nothing here" as an error
        }
    }

    static func appleWalkingRoute(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async throws -> [CLLocationCoordinate2D] {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to))
        request.transportType = .walking
        guard let line = try await MKDirections(request: request).calculate().routes.first?.polyline else {
            throw MKError(.directionsNotFound)
        }
        var points = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: line.pointCount)
        line.getCoordinates(&points, range: NSRange(location: 0, length: line.pointCount))
        return points
    }

    /// The third corner, equally far from the start and the café. side is 1 or -1.
    static func turningPoint(start: CLLocationCoordinate2D, cafe: CLLocationCoordinate2D, perimeter: Double, side: Double) -> CLLocationCoordinate2D {
        let grid = Grid(origin: start), c = grid.point(cafe)
        let base = max(hypot(c.x, c.y), 1), leg = (perimeter - base) / 2
        let height = max(0, leg * leg - base * base / 4).squareRoot()
        return grid.coordinate(.init(x: c.x / 2 - side * c.y / base * height, y: c.y / 2 + side * c.x / base * height))
    }

    /// Finds a loop past the café, trying each side in turn. The time matters most, then
    /// not repeating streets. Each try resizes the triangle by how far off the last one was.
    func plan(from start: CLLocationCoordinate2D, to cafe: Cafe, minutes: Double, sides: [Double] = [1, -1], sizeGuess: Double = 1) async throws -> Walk {
        let grid = Grid(origin: start)
        let out = Self.evenSteps(try await route(start, cafe.coordinate).map(grid.point))
        let smallest = distance(grid.point(start), grid.point(cafe.coordinate)) * 2
        var best: (walk: Walk, score: Double)?
        var lastError: Error?

        for side in sides {
            var size = max(Self.perimeter(minutes: minutes) * sizeGuess, smallest)
            for _ in 0..<3 {
                try Task.checkCancellation()
                let turn = Self.turningPoint(start: start, cafe: cafe.coordinate, perimeter: size, side: side)
                do {
                    async let toTurn = route(cafe.coordinate, turn)
                    async let toStart = route(turn, start)
                    let away = Self.evenSteps(try await toTurn.map(grid.point))
                    let home = Self.evenSteps(try await toStart.map(grid.point))
                    let path = out + Self.joinWithoutDeadEnd(away, home)
                    let walk = Walk(path: path.map(grid.coordinate), metres: Self.length(path), metresToCafe: Self.length(out),
                                    repeated: Self.repeatedShare(path), side: side,
                                    sizeUsed: size / Self.perimeter(minutes: minutes))
                    let off = walk.off(from: minutes)
                    let score = off * 2 + walk.repeated
                    if best == nil || score < best!.score { best = (walk, score) }
                    if off <= 0.12 { break }
                    size = max(size * min(max(minutes / walk.minutes, 0.6), 1.6), smallest)
                } catch let error as MKError where error.code == .loadingThrottled {
                    throw error
                } catch let error as LookupPacer.Busy {
                    throw error
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    lastError = error // the corner may be in a river or a field, so try elsewhere
                    size *= 0.85
                }
            }
            if let walk = best?.walk, walk.off(from: minutes) <= 0.12, walk.repeated <= 0.2 { break }
        }
        guard let best else { throw lastError ?? MKError(.directionsNotFound) }
        return best.walk
    }

    static func length(_ path: [Grid.Point]) -> Double {
        zip(path, path.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    /// The same path, with a point about every 10 metres.
    static func evenSteps(_ path: [Grid.Point]) -> [Grid.Point] {
        guard var previous = path.first else { return [] }
        var result = [previous]
        for next in path.dropFirst() {
            let pieces = max(1, Int((distance(previous, next) / step).rounded()))
            for i in 1...pieces {
                let t = Double(i) / Double(pieces)
                result.append(.init(x: previous.x + (next.x - previous.x) * t, y: previous.y + (next.y - previous.y) * t))
            }
            previous = next
        }
        return result
    }

    /// The turning point is only a guide, so if the path walks up a street to reach it and
    /// straight back down again, that stretch is cut out.
    static func joinWithoutDeadEnd(_ away: [Grid.Point], _ home: [Grid.Point]) -> [Grid.Point] {
        var end = away.count - 1, begin = 0
        var cut = (end, begin)
        while end > 0, begin < home.count - 1 {
            // Look a little ahead on both sides, since the two directions rarely line up exactly.
            var match: (Int, Int)?
            search: for total in 1...6 {
                for i in 0...total where end - i >= 0 && begin + total - i < home.count {
                    if distance(away[end - i], home[begin + total - i]) < 15 { match = (end - i, begin + total - i); break search }
                }
            }
            guard let match else { break }
            (end, begin) = match
            cut = match
        }
        return Array(away[...cut.0]) + Array(home[cut.1...])
    }

    /// The share of the walk that passes within 12 metres of another part of it.
    static func repeatedShare(_ path: [Grid.Point]) -> Double {
        guard path.count > 20 else { return 0 }
        let gap = 10
        let repeats = path.indices.filter { i in
            path.indices.contains { j in
                let apart = abs(i - j)
                return apart > gap && path.count - apart > gap && distance(path[i], path[j]) < 12
            }
        }
        return Double(repeats.count) / Double(path.count)
    }
}

/// Apple Maps allows 50 route lookups a minute. This waits for a free slot instead of failing.
actor LookupPacer {
    /// Thrown instead of a long wait when the search already has something to show.
    struct Busy: Error {}

    static let shared = LookupPacer()
    private let limit = 48, window = 61.0
    private var recent: [Date] = []

    /// Takes a slot and returns 0, or returns the seconds until one is free.
    private func takeSlot() -> Double {
        let now = Date()
        recent.removeAll { now.timeIntervalSince($0) > window }
        guard recent.count >= limit, let oldest = recent.first else { recent.append(now); return 0 }
        return window - now.timeIntervalSince(oldest) + 0.1
    }

    func waitForSlot(onWait: @Sendable (Int) async throws -> Void) async throws {
        while true {
            try Task.checkCancellation()
            let seconds = takeSlot()
            if seconds == 0 { return }
            try await onWait(Int(seconds.rounded(.up)))
            try await Task.sleep(for: .seconds(min(seconds, 1)))
        }
    }
}
