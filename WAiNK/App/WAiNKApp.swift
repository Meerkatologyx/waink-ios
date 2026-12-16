import SwiftUI

@main
struct WAiNKApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var garage = Garage()

    var body: some Scene {
        WindowGroup {
            ScannerView()
                .environmentObject(settings)
                .environmentObject(garage)
                .preferredColorScheme(.dark)
        }
    }
}
