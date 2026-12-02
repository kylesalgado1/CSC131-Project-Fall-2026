import MapKit
import SwiftUI
import TomTomKit
import WaitItOutCore

/// The home screen: a full-screen map of the next trip and one card that answers "when do I
/// leave?". Everything else lives in Calendar and Settings.
@MainActor
struct MapTab: View {
    let model: WaitItOutModel
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        let trip = model.nextTrip
        let destination = trip.map(model.destination(for:)) ?? model.preferences.campus
        let path = trip.map(model.outboundPath(for:)) ?? []
        NavigationStack {
            TripMap(home: model.preferences.home, destination: destination, path: path, position: $position)
                .uiCheckBanner()
                .safeAreaInset(edge: .top, alignment: .leading) {
                    HStack {
                        Text("Today · \(Fmt.shortDay(model.currentTime))")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                        Spacer()
                        Button {
                            fit(destination: destination, path: path, animated: true)
                        } label: {
                            Image(systemName: "scope")
                                .font(.body.weight(.semibold))
                                .frame(width: 40, height: 40)
                                .background(.regularMaterial, in: Circle())
                        }
                        .accessibilityLabel("Show the whole trip")
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                }
                .safeAreaInset(edge: .bottom) {
                    HomeCard(model: model)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }
                .toolbar(.hidden, for: .navigationBar)
                .onAppear { fit(destination: destination, path: path, animated: false) }
                .onChange(of: FitKey(home: model.preferences.home, destination: destination, pathCount: path.count)) {
                    fit(destination: destination, path: path, animated: true)
                }
        }
    }

    private struct FitKey: Equatable {
        let home: Place
        let destination: Place
        let pathCount: Int
    }

    private func fit(destination: Place, path: [GeoCoordinate], animated: Bool) {
        let region = TripMap.region(fitting: [model.preferences.home.coordinate, destination.coordinate] + path)
        if animated {
            withAnimation { position = .region(region) }
        } else {
            position = .region(region)
        }
    }
}

/// The one card on the home screen.
@MainActor
struct HomeCard: View {
    let model: WaitItOutModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.isLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if model.activities.isEmpty {
                empty
            } else if let trip = model.nextTrip {
                next(trip)
            } else {
                nothingSoon
            }
        }
        .card()
        .shadow(color: .black.opacity(0.12), radius: 14, y: 4)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Plan your first trip")
                .font(.headline)
            Text("Add a class or plan with its ideal arrival time, and TomTom works out when you need to leave home.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    model.beginNewActivity(on: model.today)
                } label: {
                    Label("Add Activity", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                Button("Load Sample") {
                    Task { await model.loadSamples() }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var nothingSoon: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No trips in the next 7 days")
                .font(.headline)
            HStack(spacing: 10) {
                Button("Open Calendar") { model.selectedTab = .calendar }
                    .buttonStyle(.bordered)
                Button {
                    model.beginNewActivity(on: model.today)
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func next(_ trip: Occurrence) -> some View {
        let destination = model.destination(for: trip)
        let more = model.upcomingTrips.count - 1
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("NEXT TRIP")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    if trip.isSample {
                        SampleBadge()
                    }
                }
                Text(trip.title)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(Fmt.relativeDay(trip.start, now: model.currentTime)) · starts \(Fmt.time(trip.start)) · \(destination.name)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Divider()
            CompactOutbound(model: model, occurrence: trip, onOpenSettings: { model.selectedTab = .settings })
            if model.preferences.leaveHomeRemindersEnabled, let reminder = model.reminderPreviews.first {
                Label("Reminder preview: \(Fmt.time(reminder.leaveHome)). Preview only - no system notification will be sent.", systemImage: "bell")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button("Details") { model.showDetails(trip) }
                    .buttonStyle(.bordered)
                Button("Calendar") {
                    model.select(model.displayDate(of: trip))
                    model.selectedTab = .calendar
                }
                .buttonStyle(.bordered)
                Spacer()
                if more > 0 {
                    Text("+\(more) more this week")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)
        }
    }

}
