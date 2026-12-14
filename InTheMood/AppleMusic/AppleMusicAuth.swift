import Foundation
import MusicKit

@MainActor
@Observable
final class AppleMusicAuth {
    private(set) var status: MusicAuthorization.Status = MusicAuthorization.currentStatus
    /// Non-blocking: shown as a warning so the UI flow stays testable without a subscription.
    private(set) var subscriptionWarning: String?
    var lastError: String?

    var isAuthorized: Bool { status == .authorized }

    /// Requests media library access. Returns true when authorized.
    func requestAccess() async -> Bool {
        lastError = nil
        status = await MusicAuthorization.request()
        guard status == .authorized else {
            lastError = "Apple Music access denied. Enable it in Settings → Privacy → Media & Apple Music."
            return false
        }
        if let subscription = try? await MusicSubscription.current,
           !subscription.canPlayCatalogContent {
            subscriptionWarning = "No active Apple Music subscription — playback won't work."
        }
        return true
    }
}
