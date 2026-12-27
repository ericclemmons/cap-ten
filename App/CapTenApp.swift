import SwiftUI

@main
struct CapTenApp: App {
    @StateObject private var model = CapModel.shared
    var body: some Scene {
        WindowGroup {
            MainView().environmentObject(model)
                .onOpenURL { if $0 == WidgetState.startURL { model.startFromOutside() } }
                #if os(macOS)
                .frame(width: 390, height: 760)
                #endif
        }
        #if os(macOS)
        .windowResizability(.contentSize)
        #endif
    }
}
