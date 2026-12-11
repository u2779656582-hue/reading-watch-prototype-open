import SwiftUI

@main @MainActor
struct BackToReadingApp: App {
    @State private var store = ReadingStore(device: Self.device, smoke: Self.smoke)

    var body: some Scene {
        WindowGroup { ReadingHome(store: store) }
    }

    static var device: Device {
        #if os(watchOS)
        .watch
        #else
        .phone
        #endif
    }

    static var smoke: Bool {
        #if SMOKE_TEST
        true
        #else
        false
        #endif
    }
}
