import SwiftUI
import WidgetKit

@main
struct RideSyncWidgetsBundle: WidgetBundle {
    var body: some Widget {
        QuickRideWidget()
        RideLiveActivityWidget()
    }
}

enum WidgetColors {
    static let primary = Color(red: 0.145, green: 0.388, blue: 0.922)
    static let cyan = Color(red: 0.024, green: 0.714, blue: 0.831)
    static let midnight = Color(red: 0.043, green: 0.067, blue: 0.125)
    static let success = Color(red: 0.063, green: 0.725, blue: 0.506)
}
