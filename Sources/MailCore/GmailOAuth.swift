import CryptoKit
import Foundation

public struct GmailCredentials: Codable, Sendable {
    public let address: String
    let client: GmailDesktopClient
    let refreshToken: String
}

struct GmailDesktopClient: Codable, Sendable {
    let clientID: String
    let clientSecret: String

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientSecret = "client_secret"
    }
}

extension Data {
    var gmailBase64: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public struct GmailAuthorization: Sendable {
    private struct Configuration: Decodable {
        let installed: GmailDesktopClient
    }

    private let client: GmailDesktopClient
    private let verifier: String
    public let state: String

    public init(configuration: Data) throws {
        guard let config = try? JSONDecoder().decode(Configuration.self, from: configuration),
            config.installed.clientID.hasSuffix(".apps.googleusercontent.com"),
            !config.installed.clientSecret.isEmpty
        else { throw ProviderError.configuration }
        client = config.installed
        verifier = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).gmailBase64 }
        state = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).gmailBase64 }
    }

    private static let read = "https://www.googleapis.com/auth/gmail.readonly"
    private static let send = "https://www.googleapis.com/auth/gmail.send"
    private static let scopes = [read, send]

    private func redirect(_ port: UInt16) -> String { "http://127.0.0.1:\(port)/" }

    public func authorizationURL(port: UInt16) throws -> URL {
        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).gmailBase64
        url?.queryItems = [
            URLQueryItem(name: "client_id", value: client.clientID),
            URLQueryItem(name: "redirect_uri", value: redirect(port)),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent select_account"),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
        ]
        guard let result = url?.url else { throw ProviderError.configuration }
        return result
    }

    public func exchange(code: String, port: UInt16) async throws -> GmailCredentials {
        try await exchange(code: code, port: port, transport: GmailHTTP.shared)
    }

    func exchange(code: String, port: UInt16, transport: any GmailTransport) async throws -> GmailCredentials {
        let token = try await client.requestToken(
            [
                "grant_type": "authorization_code", "redirect_uri": redirect(port),
                "code_verifier": verifier, "code": code,
            ], transport: transport)
        let granted = Set((token.scope ?? "").split(separator: " ").map(String.init))
        switch (granted.contains(Self.read), granted.contains(Self.send)) {
        case (false, false): throw GmailError.missingPermissions
        case (false, true): throw GmailError.missingRead
        case (true, false): throw GmailError.missingSend
        case (true, true): break
        }
        guard let refresh = token.refreshToken, !refresh.isEmpty else { throw GmailError.missingRefresh }
        struct Profile: Decodable { let emailAddress: String }
        let profile: Profile = try await GmailAPI(token: token.accessToken, transport: transport).get("profile")
        let address = profile.emailAddress
        guard address.contains("@"), !address.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            throw GmailError.profile
        }
        return GmailCredentials(address: address, client: client, refreshToken: refresh)
    }
}

struct GmailToken: Decodable, Sendable {
    let accessToken: String
    let expiresIn: Int
    let refreshToken: String?
    let scope: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case scope
    }
}

extension GmailDesktopClient {
    func requestToken(_ fields: [String: String], transport: any GmailTransport) async throws -> GmailToken {
        guard let endpoint = URL(string: "https://oauth2.googleapis.com/token") else {
            throw ProviderError.configuration
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var values = fields
        values["client_secret"] = clientSecret
        values["client_id"] = clientID
        let form = try values.sorted { $0.key < $1.key }.map { key, value in
            guard let encoded = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
                throw ProviderError.configuration
            }
            return key + "=" + encoded
        }
        request.httpBody = Data(form.joined(separator: "&").utf8)
        let (body, status) = try await transport.execute(request)
        let renewing = fields["grant_type"] == "refresh_token"
        guard status == 200 else { throw GmailError.token(body, status: status, renewing: renewing) }
        guard let token = try? JSONDecoder().decode(GmailToken.self, from: body),
            !token.accessToken.isEmpty, token.expiresIn > 0
        else { throw renewing ? GmailError.refresh : GmailError.exchange }
        return token
    }
}
