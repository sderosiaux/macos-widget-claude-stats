import Foundation

/// Access tokens minted from the Application Default Credentials that
/// `gcloud auth application-default login` writes. Read from the file rather
/// than through gcloud: no process per refresh, and the GUI app needs no PATH.
actor GoogleCredentials {
    static let shared = GoogleCredentials()

    private static let adcFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/gcloud/application_default_credentials.json")
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")

    private var cached: (token: String, expiry: Date)?

    func accessToken() async throws -> String {
        if let cached, cached.expiry > Date().addingTimeInterval(60) {
            return cached.token
        }
        let fresh = try await refresh(using: loadCredentials())
        cached = fresh
        return fresh.token
    }

    func invalidate() {
        cached = nil
    }

    private func loadCredentials() throws -> AuthorizedUser {
        guard let data = try? Data(contentsOf: Self.adcFile) else {
            throw GeminiQuotaError.noCredentials
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let credentials = try? decoder.decode(AuthorizedUser.self, from: data),
              credentials.type == "authorized_user" else {
            throw GeminiQuotaError.unsupportedCredentials
        }
        return credentials
    }

    private func refresh(using credentials: AuthorizedUser) async throws -> (token: String, expiry: Date) {
        guard let tokenURL = Self.tokenURL else { throw GeminiQuotaError.unsupportedCredentials }
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncoded([
            "grant_type": "refresh_token",
            "client_id": credentials.clientId,
            "client_secret": credentials.clientSecret,
            "refresh_token": credentials.refreshToken,
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // invalid_grant / invalid_rapt: the refresh token was revoked or the
            // Workspace reauthentication policy expired it.
            throw status == 400 || status == 401
                ? GeminiQuotaError.signInExpired
                : GeminiQuotaError.http(status, "token refresh failed")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let token = try decoder.decode(TokenResponse.self, from: data)
        return (token.accessToken, Date().addingTimeInterval(TimeInterval(token.expiresIn)))
    }

    private func formEncoded(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields
            .map { key, value in
                let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(key)=\(encoded)"
            }
            .joined(separator: "&")
        return Data(body.utf8)
    }
}

private struct AuthorizedUser: Decodable {
    let type: String
    let clientId: String
    let clientSecret: String
    let refreshToken: String
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let expiresIn: Int
}
