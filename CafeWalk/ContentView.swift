import MapKit
import SwiftUI

extension Color {
    static let ink = Color(red: 0.20, green: 0.13, blue: 0.10)
    static let paper = Color(red: 0.98, green: 0.96, blue: 0.93)
    static let rose = Color(red: 0.69, green: 0.29, blue: 0.42)
    static let blush = Color(red: 0.96, green: 0.76, blue: 0.81)
}

extension Font {
    // Bodoni 72 comes with iOS.
    static let title = Font.custom("BodoniSvtyTwoITCTT-BookIta", size: 34, relativeTo: .largeTitle)
    static let cafeName = Font.custom("BodoniSvtyTwoITCTT-Bold", size: 20, relativeTo: .title3)
}

struct ContentView: View {
    @StateObject private var model = WalkModel()

    var body: some View {
        MapReader { map in
            Map(position: $model.camera) {
                UserAnnotation()
                ForEach(model.routes.filter { $0.id != model.selectedID }) { option in
                    MapPolyline(coordinates: option.walk.path).stroke(Color.ink.opacity(0.3), lineWidth: 4)
                }
                if let option = model.selected {
                    MapPolyline(coordinates: option.walk.path).stroke(Color.rose, lineWidth: 6)
                    Annotation(option.cafe.name, coordinate: option.cafe.coordinate) { Pin(color: .rose) }
                }
                if let start = model.start {
                    Annotation("Start", coordinate: start) { Pin(color: .ink) }
                }
            }
            .tint(.blue) // the dot showing where you are
            .onTapGesture { spot in
                if let coordinate = map.convert(spot, from: .local) { model.mapTapped(coordinate) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { panel }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Café Walk").font(.title)
                Spacer()
                Button("Use my location", systemImage: "location.fill") { model.useMyLocation() }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            Picker("How long?", selection: $model.minutes) {
                ForEach([30, 45, 60], id: \.self) { Text("\($0) min").tag($0) }
            }
            .pickerStyle(.segmented)
            if !model.message.isEmpty { Text(model.message) }
            if !model.routes.isEmpty {
                VStack(spacing: 6) {
                    ForEach(model.routes) { option in
                        RouteRow(option: option, isSelected: option.id == model.selectedID) { model.select(option) }
                    }
                }
                HStack {
                    Button("Directions to the café") { model.openCafeInMaps() }
                    Spacer()
                    Button("Change start") { model.changeStart() }
                }
                .underline()
                .frame(minHeight: 44)
            }
            Button { model.showRoutes(different: model.hasPlanned) } label: {
                HStack(spacing: 10) {
                    if model.planning { ProgressView().tint(Color.ink) }
                    Text(model.planning ? "Finding routes…" : model.routes.isEmpty ? "Plan my walk" : "Show different routes")
                }
            }
            .buttonStyle(MainButtonStyle())
            .disabled(model.start == nil || model.planning)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .padding(20)
        .background(Color.paper.ignoresSafeArea())
        .environment(\.colorScheme, .light)
    }
}

struct RouteRow: View {
    let option: RouteOption
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 1) {
                Text(option.cafe.name).font(.cafeName).lineLimit(1)
                Text("\(Int(option.walk.minutes.rounded())) min, \(option.walk.metres / 1000, specifier: "%.1f") km. \(option.isSecondLoop ? "Another way round." : "Café after \(Int(option.walk.minutesToCafe.rounded())) min.")")
                    .font(.subheadline)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.blush : Color.white)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct MainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(isEnabled ? Color.white : Color.ink)
            .background(isEnabled ? Color.rose : Color.blush)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct Pin: View {
    let color: Color
    var body: some View {
        Circle().fill(color).frame(width: 18, height: 18)
            .padding(4).background(.white, in: Circle()).shadow(radius: 2)
    }
}
