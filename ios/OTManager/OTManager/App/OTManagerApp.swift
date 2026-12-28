import SwiftUI

@main
struct OTManagerApp: App {
  var body: some Scene {
    WindowGroup {
      ControlWebView()
        #if targetEnvironment(macCatalyst)
        .frame(minWidth: 1024, minHeight: 700)
        #endif
    }
    #if targetEnvironment(macCatalyst)
    .defaultSize(width: 1280, height: 840)
    #endif
  }
}
