import SwiftUI

@main
struct SmartPeakApp: App {
    @StateObject private var model = BandModel()

    var body: some Scene {
        WindowGroup {
            BandView(model: model)
        }
    }
}
