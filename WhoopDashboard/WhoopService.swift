import Foundation
import AuthenticationServices
import UIKit

enum WhoopError: LocalizedError {
    case notConfigured
    case notConnected
    case cancelled
    case stateMismatch
    case noCode
    case badResponse(Int, String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Add your WHOOP client ID and secret in Settings first."
        case .notConnected: "Not connected to WHOOP. Connect your account in Settings."
        case .cancelled: "WHOOP sign-in was cancelled."
        case .stateMismatch: "WHOOP sign-in could not be verified. Try connecting again."
        case .noCode: "WHOOP did not return an authorization code."
        case let .badResponse(code, body): "WHOOP returned an error (\(code)). \(body)"
        }
    }
}

struct WhoopTokens: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Double?
}

/// Talks to the official WHOOP API: OAuth sign-in, token refresh and paged reads.
@MainActor
final class WhoopService: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let base = URL(string: "https://api.prod.whoop.com")!
    static let callbackScheme = "whoopdash"
    static let redirectURI = "whoopdash://callback"
    static let scopes = ["offline", "read:profile", "read:body_measurement", "read:recovery", "read:sleep", "read:cycles", "read:workout"]

    private var authSession: ASWebAuthenticationSession?
    private var refreshTask: Task<WhoopTokens, Error>?
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    // MARK: Stored credentials (Keychain)

    var clientID: String { Keychain.get("client_id") ?? "" }
    var clientSecret: String { Keychain.get("client_secret") ?? "" }
    var isConfigured: Bool { !clientID.isEmpty && !clientSecret.isEmpty }

    func saveCredentials(clientID: String, clientSecret: String) {
        Keychain.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), for: "client_id")
        Keychain.set(clientSecret.trimmingCharacters(in: .whitespacesAndNewlines), for: "client_secret")
    }

    var tokens: WhoopTokens? {
        get {
            guard let s = Keychain.get("tokens"), let data = s.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(WhoopTokens.self, from: data)
        }
        set {
            let s = newValue.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
            Keychain.set(s, for: "tokens")
        }
    }

    var isConnected: Bool { tokens != nil }

    // MARK: Sign-in

    func signIn() async throws {
        guard isConfigured else { throw WhoopError.notConfigured }
        let state = Self.randomState()
        var c = URLComponents(url: Self.base.appendingPathComponent("oauth/oauth2/auth"), resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
        ]
        guard let authURL = c.url else { throw WhoopError.noCode }

        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: Self.callbackScheme) { url, error in
                if let url {
                    cont.resume(returning: url)
                } else if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                    cont.resume(throwing: WhoopError.cancelled)
                } else {
                    cont.resume(throwing: error ?? WhoopError.noCode)
                }
            }
            session.presentationContextProvider = self
            authSession = session
            session.start()
        }
        authSession = nil

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let err = items.first(where: { $0.name == "error" })?.value {
            let desc = items.first(where: { $0.name == "error_description" })?.value ?? err
            throw WhoopError.badResponse(400, desc)
        }
        guard items.first(where: { $0.name == "state" })?.value == state else { throw WhoopError.stateMismatch }
        guard let code = items.first(where: { $0.name == "code" })?.value else { throw WhoopError.noCode }
        tokens = try await tokenRequest([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
        ], previous: nil)
    }

    func signOut() async {
        if let t = tokens {
            // Best effort: revoke this app's access on WHOOP's side too.
            var req = URLRequest(url: Self.base.appendingPathComponent("developer/v2/user/access"))
            req.httpMethod = "DELETE"
            req.setValue("Bearer \(t.accessToken)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: req)
        }
        tokens = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }

    // MARK: Tokens

    private func tokenRequest(_ params: [String: String], previous: WhoopTokens?) async throws -> WhoopTokens {
        var req = URLRequest(url: Self.base.appendingPathComponent("oauth/oauth2/token"))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        var all = params
        all["client_id"] = clientID
        all["client_secret"] = clientSecret
        req.httpBody = Self.formEncode(all).data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw WhoopError.badResponse(status, String(decoding: data.prefix(300), as: UTF8.self))
        }
        let t = try decoder.decode(TokenResponse.self, from: data)
        return WhoopTokens(
            accessToken: t.accessToken,
            // WHOOP rotates refresh tokens; keep the old one only if none came back.
            refreshToken: t.refreshToken ?? previous?.refreshToken,
            expiresAt: Date().addingTimeInterval(t.expiresIn ?? 3600)
        )
    }

    private func refresh() async throws -> WhoopTokens {
        if let refreshTask { return try await refreshTask.value }
        guard let current = tokens, let rt = current.refreshToken else { throw WhoopError.notConnected }
        let task = Task { () throws -> WhoopTokens in
            try await self.tokenRequest(["grant_type": "refresh_token", "refresh_token": rt, "scope": "offline"], previous: current)
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let fresh = try await task.value
            tokens = fresh
            return fresh
        } catch let WhoopError.badResponse(code, _) where code == 400 || code == 401 {
            tokens = nil
            throw WhoopError.notConnected
        }
    }

    private func validAccessToken() async throws -> String {
        guard var t = tokens else { throw WhoopError.notConnected }
        if t.expiresAt.timeIntervalSinceNow < 60 { t = try await refresh() }
        return t.accessToken
    }

    // MARK: API

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], retried: Bool = false) async throws -> T {
        let token = try await validAccessToken()
        var c = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query }
        var req = URLRequest(url: c.url!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && !retried {
            _ = try await refresh()
            return try await get(path, query: query, retried: true)
        }
        if status == 429 && !retried {
            try await Task.sleep(for: .seconds(5))
            return try await get(path, query: query, retried: true)
        }
        guard (200..<300).contains(status) else {
            throw WhoopError.badResponse(status, String(decoding: data.prefix(300), as: UTF8.self))
        }
        return try decoder.decode(T.self, from: data)
    }

    private func collect<T: Decodable>(_ path: String, start: Date, end: Date) async throws -> [T] {
        var out: [T] = []
        var next: String?
        for _ in 0..<100 {
            var q = [
                URLQueryItem(name: "limit", value: "25"),
                URLQueryItem(name: "start", value: DayKey.iso(start)),
                URLQueryItem(name: "end", value: DayKey.iso(end)),
            ]
            if let next { q.append(URLQueryItem(name: "nextToken", value: next)) }
            let page: WhoopPage<T> = try await get(path, query: q)
            out += page.records
            next = page.nextToken
            if next?.isEmpty ?? true { break }
        }
        return out
    }

    func fetch(days: Int) async throws -> DashboardData {
        let end = Date()
        // One extra day so the oldest day's sleep (which starts the evening before) is included.
        let start = end.addingTimeInterval(-Double(days + 1) * 86_400)
        async let profile: WhoopProfile? = try? get("developer/v2/user/profile/basic")
        async let recovery: [WhoopRecovery] = collect("developer/v2/recovery", start: start, end: end)
        async let sleep: [WhoopSleep] = collect("developer/v2/activity/sleep", start: start, end: end)
        async let cycles: [WhoopCycle] = collect("developer/v2/cycle", start: start, end: end)
        async let workouts: [WhoopWorkout] = collect("developer/v2/activity/workout", start: start, end: end)
        let raw = try await WhoopRaw(profile: profile, recovery: recovery, sleep: sleep, cycles: cycles, workouts: workouts)
        return Normalizer.normalize(raw, days: days)
    }

    // MARK: Helpers

    private static func randomState() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    private static func formEncode(_ params: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }
}
