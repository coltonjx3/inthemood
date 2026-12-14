import SwiftUI

struct RootView: View {
    @Environment(ServiceSession.self) private var services

    var body: some View {
        if services.service == nil || !services.isConnected {
            ConnectView()
        } else if services.source == nil {
            SourcePickerView()
        } else {
            PlayerView()
        }
    }
}
