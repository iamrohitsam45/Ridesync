import SwiftUI
import RideSyncKit

struct PassengerTabView: View {
    @Environment(DependencyContainer.self) private var container
    @Environment(SessionStore.self) private var session
    let user: UserProfile
    @State private var tab: Tab = .home
    @State private var homeModel: PassengerHomeViewModel?

    enum Tab: Hashable { case home, activity, wallet, profile }

    var body: some View {
        TabView(selection: $tab) {
            Group {
                if let homeModel {
                    PassengerHomeView(model: homeModel)
                } else {
                    ProgressView()
                }
            }
            .tabItem { Label("Home", systemImage: "map.fill") }
            .tag(Tab.home)

            RideHistoryView(userId: user.id)
                .tabItem { Label("Activity", systemImage: "clock.arrow.circlepath") }
                .tag(Tab.activity)

            WalletView()
                .tabItem { Label("Wallet", systemImage: "wallet.pass.fill") }
                .tag(Tab.wallet)

            ProfileView(user: user)
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
                .tag(Tab.profile)
        }
        .onAppear {
            if homeModel == nil { homeModel = PassengerHomeViewModel(user: user, container: container) }
        }
        .onChange(of: session.pendingDeepLink) { _, link in
            guard let link else { return }
            if case .book(let placeId) = link {
                tab = .home
                if let placeId, let model = homeModel,
                   let place = (model.popularPlaces + model.recents).first(where: { $0.id == placeId }), model.phase == .idle {
                    Task { await model.selectDestination(place) }
                }
            }
            session.pendingDeepLink = nil
        }
    }
}
