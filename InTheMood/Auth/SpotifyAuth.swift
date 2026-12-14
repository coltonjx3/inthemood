import Foundation
import AuthenticationServices
import UIKit

@MainActor
@Observable
final class SpotifyAuth {
    struct Tokens: Codable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
    }

    enum AuthError: LocalizedError {
        case notAuthorized
        case badResponse(Int, String)
        case missingClientID

        var errorDescription: String? {
            switch self {
            case .notAuthorized: "Not connected to Spotify."
            case .badResponse(let code, let body): "Spotify auth failed (\(code)): \(body)"
            case .missingClientID: "Add your Spotify Client ID in AppConfig.swift first."
            }
        }
    }

    private(set) var isAuthorized = false
    private(set) var isConnecting = false
    var lastError: String?

    private var tokens: Tokens?
    private var refreshTask: Task<Tokens, Error>?
    private var webAuthSession: ASWebAuthenticationSession?
    private let contextProvider = WebAuthContextProvider()

    init() {
        if let data = KeychainStore.load(),
           let stored = try? JSONDecoder().decode(Tokens.self, from: data) {
            tokens = stored
            isAuthorized = true
        }
    }

    // MARK: - Connect flow

    func connect() async {
        guard AppConfig.isClientIDConfigured else {
            lastError = AuthError.missingClientID.errorDescription
            return
        }
        isConnecting = true
        lastError = nil
        defer { isConnecting = false }

        do {
            let verifier = PKCE.generateVerifier()
            let code = try await authorizationCode(verifier: verifier)
            let newTokens = try await requestTokens(form: [
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": AppConfig.redirectURI,
                "client_id": AppConfig.clientID,
                "code_verifier": verifier,
            ], fallbackRefreshToken: nil)
            store(newTokens)
            isAuthorized = true
        } catch is CancellationError {
            // user dismissed the sheet
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // user dismissed the sheet
        } catch {
            lastError = error.localizedDescription
        }
    }

    func disconnect() {
        KeychainStore.delete()
        tokens = nil
        isAuthorized = false
    }

    private func authorizationCode(verifier: String) async throws -> String {
        var components = URLComponents(url: AppConfig.accountsBaseURL.appending(path: "authorize"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: AppConfig.clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: AppConfig.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: PKCE.challenge(for: verifier)),
            URLQueryItem(name: "scope", value: AppConfig.scopes.joined(separator: " ")),
        ]

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: components.url!,
                callbackURLScheme: AppConfig.callbackScheme
            ) { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: error ?? AuthError.notAuthorized)
                }
            }
            session.presentationContextProvider = contextProvider
            session.prefersEphemeralWebBrowserSession = false
            webAuthSession = session
            session.start()
        }

        let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems
        if let code = items?.first(where: { $0.name == "code" })?.value {
            return code
        }
        let reason = items?.first(where: { $0.name == "error" })?.value ?? "no code returned"
        throw AuthError.badResponse(0, reason)
    }

    // MARK: - Tokens

    /// Returns a valid access token, refreshing it first if it expires within 60s.
    func validAccessToken() async throws -> String {
        guard let current = tokens else { throw AuthError.notAuthorized }
        if current.expiresAt.timeIntervalSinceNow > 60 {
            return current.accessToken
        }
        if let inFlight = refreshTask {
            return try await inFlight.value.accessToken
        }
        let task = Task { [current] in
            try await self.requestTokens(form: [
                "grant_type": "refresh_token",
                "refresh_token": current.refreshToken,
                "client_id": AppConfig.clientID,
            ], fallbackRefreshToken: current.refreshToken)
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let refreshed = try await task.value
            store(refreshed)
            return refreshed.accessToken
        } catch let AuthError.badResponse(code, _) where code == 400 || code == 401 {
            // refresh token revoked — force re-connect
            disconnect()
            throw AuthError.notAuthorized
        }
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let expiresIn: Int
        let refreshToken: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }
    }

    private func requestTokens(form: [String: String], fallbackRefreshToken: String?) async throws -> Tokens {
        var request = URLRequest(url: AppConfig.accountsBaseURL.appending(path: "api/token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw AuthError.badResponse(status, String(data: data, encoding: .utf8) ?? "")
        }
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let refresh = decoded.refreshToken ?? fallbackRefreshToken else {
            throw AuthError.badResponse(status, "no refresh token in response")
        }
        return Tokens(
            accessToken: decoded.accessToken,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(TimeInterval(decoded.expiresIn))
        )
    }

    private func store(_ newTokens: Tokens) {
        tokens = newTokens
        if let data = try? JSONEncoder().encode(newTokens) {
            KeychainStore.save(data)
        }
    }
}

private final class WebAuthContextProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first ?? ASPresentationAnchor()
    }
}
