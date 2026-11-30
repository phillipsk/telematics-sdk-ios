import SwiftUI
import TelematicsEngine

struct MainTabItem {
    let index: Int
    let title: String
    let navTitle: String
    let icon: String
    let identifier: String
}

@main
struct TelematicsLabApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = TelematicsSdkStore()
    @State private var selectedTab: Int = 0

    private let tabs: [MainTabItem] = [
        MainTabItem(index: 0, title: "Drive", navTitle: "Telematics Lab", icon: "car.fill", identifier: "tab_drive"),
        MainTabItem(index: 1, title: "Sensors", navTitle: "Sensors Lab", icon: "waveform.path.ecg", identifier: "tab_sensors"),
        MainTabItem(index: 2, title: "Trips", navTitle: "Trips & Setup", icon: "map.fill", identifier: "tab_trips"),
        MainTabItem(index: 3, title: "Guide", navTitle: "Architecture Guide", icon: "book.fill", identifier: "tab_guide")
    ]

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                VStack(spacing: 0) {
                    TabView(selection: $selectedTab) {
                        DriveView(store: store, live: store.live)
                            .tag(0)
                        SensorsLabView(store: store, live: store.live)
                            .tag(1)
                        TripsView(store: store, live: store.live, selectedTab: $selectedTab)
                            .tag(2)
                        GuideView(store: store, live: store.live)
                            .tag(3)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .accessibilityIdentifier("main_pager")

                    Divider()
                    HStack(spacing: 0) {
                        ForEach(tabs, id: \.index) { tab in
                            let isSelected = selectedTab == tab.index
                            Button {
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    selectedTab = tab.index
                                }
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: tab.icon)
                                        .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                                    Text(tab.title)
                                        .font(.caption2.weight(isSelected ? .semibold : .regular))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(tab.identifier)
                        }
                    }
                    .padding(.horizontal, 8)
                    .background(.ultraThinMaterial)
                }
                .navigationTitle(tabs[selectedTab].navTitle)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: String.self) { tripId in
                    if let trip = store.savedTrips.first(where: { $0.id == tripId }) {
                        TripDetailView(
                            trip: trip,
                            thresholdG: store.config.hardBrakeG,
                            onUpdateMeta: { label, role, mode in
                                store.updateTripMetadata(tripId: trip.id, label: label, seatRole: role, mode: mode)
                            },
                            onDelete: {
                                store.deleteTrip(trip.id)
                            }
                        )
                    } else {
                        Text("Trip not found")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .onChange(of: scenePhase) { _, newPhase in
                store.onScenePhaseChanged(newPhase == .active)
            }
        }
    }
}
