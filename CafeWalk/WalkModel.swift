import CoreLocation
import MapKit
import SwiftUI

/// One walk you can choose.
struct RouteOption: Identifiable {
    let id = UUID()
    let cafe: Cafe
    let walk: Walk
    var isSecondLoop = false // another way round to a café that is already listed
}

/// Everything the screen shows, and the actions behind its buttons.
@MainActor
final class WalkModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let routesToShow = 3

    @Published var start: CLLocationCoordinate2D?
    @Published var minutes = 45 { didSet { if minutes != oldValue, hasPlanned { showRoutes() } } }
    @Published private(set) var routes: [RouteOption] = []
    @Published private(set) var selectedID: UUID?
    @Published var message = WalkModel.welcome
    @Published private(set) var planning = false
    @Published private(set) var hasPlanned = false
    @Published var camera: MapCameraPosition = .userLocation(fallback: .automatic)

    var selected: RouteOption? { routes.first { $0.id == selectedID } }

    private static let welcome = "Use your location, or tap the map to choose a start."
    private var found: [Int: [RouteOption]] = [:] // finished routes for each length, so switching back is instant
    private var nearby: [Cafe] = []               // every café around this start
    private var untried: [Int: [Cafe]] = [:]      // cafés not suggested yet for each length
    private var task: Task<Void, Never>?
    private var waitingForLocation = false
    private let location = CLLocationManager()

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    /// Taps only move the start before planning, so a stray tap can't lose your routes.
    func mapTapped(_ coordinate: CLLocationCoordinate2D) {
        if !hasPlanned { setStart(coordinate) }
    }

    func setStart(_ coordinate: CLLocationCoordinate2D) {
        changeStart()
        start = coordinate
        message = "Start chosen. Tap the map to move it."
    }

    func changeStart() {
        task?.cancel()
        waitingForLocation = false
        planning = false
        hasPlanned = false
        start = nil
        routes = []
        selectedID = nil
        found = [:]
        nearby = []
        untried = [:]
        message = Self.welcome
    }

    func select(_ option: RouteOption) {
        selectedID = option.id
        let path = option.walk.path
        let area = MKPolyline(coordinates: path, count: path.count).boundingMapRect
        withAnimation { camera = .rect(area.insetBy(dx: -area.width * 0.15 - 500, dy: -area.height * 0.15 - 500)) }
    }

    /// Shows routes for the chosen length: the ones already found, or new ones.
    func showRoutes(different: Bool = false) {
        guard let start else { return }
        task?.cancel()
        hasPlanned = true
        message = ""
        let length = minutes
        if !different, let ready = found[length] {
            planning = false
            routes = ready
            if let first = ready.first { select(first) }
            return
        }
        planning = true
        routes = []
        selectedID = nil
        task = Task {
            // A short pause, so tapping through the lengths doesn't start a search for each one.
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { await findRoutes(from: start, length: length) }
        }
    }

    private func findRoutes(from start: CLLocationCoordinate2D, length: Int) async {
        let wanted = Double(length)
        var planner = LoopPlanner()
        planner.route = { [weak self] from, to in
            let model = self
            try await LookupPacer.shared.waitForSlot { seconds in try await model?.wait(seconds, length: length) }
            return try await LoopPlanner.appleWalkingRoute(from: from, to: to)
        }
        var sizeGuess = 1.0
        var closest: RouteOption? // used only if nothing fits the time well
        var problem: Error?

        func add(_ option: RouteOption) {
            if option.walk.off(from: wanted) <= 0.15 {
                routes.append(option)
                if routes.count == 1 { select(option) }
            } else if option.walk.off(from: wanted) < closest?.walk.off(from: wanted) ?? .infinity {
                closest = option
            }
        }

        do {
            if untried[length, default: []].isEmpty {
                if nearby.isEmpty {
                    let cafes = try await LoopPlanner.findCafes(near: start)
                    try Task.checkCancellation()
                    nearby = cafes
                }
                untried[length] = nearby.filter { LoopPlanner.suits($0, start: start, minutes: wanted) }.shuffled()
            }
            for _ in 0..<6 where routes.count < Self.routesToShow {
                guard let cafe = untried[length]?.popLast() else { break }
                do {
                    let walk = try await planner.plan(from: start, to: cafe, minutes: wanted, sizeGuess: sizeGuess)
                    try Task.checkCancellation()
                    message = ""
                    sizeGuess = walk.sizeUsed
                    add(RouteOption(cafe: cafe, walk: walk))
                } catch let error as MKError where error.code != .loadingThrottled {
                    problem = error // this café can't be reached on foot, so try the next
                }
            }
            // Too few cafés nearby: offer the other way round to the ones we have.
            for option in routes where routes.count < Self.routesToShow {
                guard let walk = try? await planner.plan(from: start, to: option.cafe, minutes: wanted, sides: [-option.walk.side], sizeGuess: sizeGuess) else { continue }
                try Task.checkCancellation()
                if walk.off(from: wanted) <= 0.15 { add(RouteOption(cafe: option.cafe, walk: walk, isSecondLoop: true)) }
            }
        } catch {
            if Task.isCancelled { return } // something newer replaced this search
            problem = error
        }
        if Task.isCancelled { return }

        planning = false
        message = ""
        if routes.isEmpty, let closest {
            routes = [closest]
            select(closest)
            message = "The paths here don’t fit \(length) minutes well. This is the closest."
        }
        if !routes.isEmpty {
            found[length] = routes
        } else if (problem as? MKError)?.code == .loadingThrottled {
            message = "Apple Maps needs a short break. Try again in a minute."
        } else if problem != nil {
            message = "Apple Maps couldn’t find a walk. Check your connection, then try again."
        } else {
            message = "No cafés found within reach. Try a longer walk or another start."
        }
    }

    /// Explains a wait, or ends the search if there are already routes to show.
    private func wait(_ seconds: Int, length: Int) throws {
        if !routes.isEmpty, seconds > 3 { throw LookupPacer.Busy() }
        if planning, length == minutes { message = "Apple Maps limits how fast we can look. Continuing in \(seconds) s." }
    }

    func openCafeInMaps() {
        guard let cafe = selected?.cafe else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: cafe.coordinate))
        item.name = cafe.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }

    // MARK: Location

    func useMyLocation() {
        waitingForLocation = true
        switch location.authorizationStatus {
        case .notDetermined: location.requestWhenInUseAuthorization()
        case .denied, .restricted: locationFailed()
        default:
            message = "Finding you…"
            location.requestLocation()
        }
    }

    private func locationFailed() {
        waitingForLocation = false
        message = "Your location isn’t available. Tap the map to choose a start, or allow location in Settings."
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if waitingForLocation, location.authorizationStatus != .notDetermined { useMyLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let here = locations.last?.coordinate else { return }
        Task { @MainActor in
            guard waitingForLocation else { return }
            setStart(here)
            withAnimation { camera = .region(MKCoordinateRegion(center: here, latitudinalMeters: 1500, longitudinalMeters: 1500)) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in if waitingForLocation { locationFailed() } }
    }
}
