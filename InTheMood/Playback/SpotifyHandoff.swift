import Foundation
import UIKit
import SpotifyiOS

/// One-tap start when no Spotify device is open: the Spotify iOS SDK's
/// `authorizeAndPlayURI` hands off to the Spotify app, which starts the track
/// and comes straight back to `in-the-mood://callback`. After that the phone
/// is a Spotify Connect device, so everything else stays on the Web API — the
/// App Remote connection itself is never kept open.
@MainActor
final class SpotifyHandoff {
    static let appStoreURL = URL(string: "https://apps.apple.com/app/spotify-music-and-podcasts/id324684580")!
    static let openURL = URL(string: "spotify:")!

    private lazy var appRemote: SPTAppRemote = {
        let configuration = SPTConfiguration(clientID: AppConfig.clientID,
                                             redirectURL: URL(string: AppConfig.redirectURI)!)
        return SPTAppRemote(configuration: configuration, logLevel: .none)
    }()

    /// Needs `spotify` in LSApplicationQueriesSchemes (InTheMood-Info.plist).
    var isSpotifyInstalled: Bool { UIApplication.shared.canOpenURL(Self.openURL) }

    /// Asks the Spotify app to play `uri`. True when Spotify is installed and
    /// took the request (not proof that it played — check the Web API after).
    func play(uri: String) async -> Bool {
        guard isSpotifyInstalled else { return false }
        return await withCheckedContinuation { continuation in
            var resumed = false
            appRemote.authorizeAndPlayURI(uri) { ok in
                DispatchQueue.main.async {
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(returning: ok)
                }
            }
        }
    }

    /// Spotify's reply to the handoff. nil if `url` isn't one; otherwise the
    /// error Spotify reported, or "" when it went fine.
    func reply(from url: URL) -> String? {
        guard url.scheme == AppConfig.callbackScheme else { return nil }
        let params = appRemote.authorizationParameters(from: url) ?? [:]
        return params[SPTAppRemoteErrorDescriptionKey] ?? ""
    }
}
