import Foundation

/// Gemini Enterprise quota, read from businessaicode — the API Antigravity
/// generates through when signed in with a Google Cloud licence.
///
/// `agy usage` is not used: for enterprise sign-ins it reports the consumer
/// Code Assist pool, which stays at 100% however much the licence is used.
/// Neither endpoint here is documented; both were taken from agy 1.5.25.
enum GeminiQuotaService {
    private static let baseURL = "https://businessaicode.googleapis.com/v1beta"

    static func fetch() async -> PlanQuota {
        do {
            let token = try await GoogleCredentials.shared.accessToken()
            guard let license = try await fetchLicense(token: token) else {
                return .unavailable("No Gemini Enterprise licence on this Google account")
            }
            let windows = try await fetchWindows(for: license, token: token)
            return .available(plan: license.tierDisplayName ?? license.userTier, windows: windows)
        } catch let error as GeminiQuotaError {
            if case .signInExpired = error {
                await GoogleCredentials.shared.invalidate()
            }
            AppLog.write("gemini quota: \(error.message)")
            return .unavailable(error.message)
        } catch {
            AppLog.write("gemini quota: \(error.localizedDescription)")
            return .unavailable(error.localizedDescription)
        }
    }

    /// The licence carries the tier `fetchQuotaStatus` insists on and the
    /// project/location the quota is attached to.
    private static func fetchLicense(token: String) async throws -> License? {
        guard let url = URL(string: "\(baseURL):fetchLicenses") else { return nil }
        let response: LicensesResponse = try await get(url, token: token)
        return response.licenses?.first
    }

    private static func fetchWindows(for license: License, token: String) async throws -> [QuotaWindow] {
        let pathAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        guard let project = license.projectId.addingPercentEncoding(withAllowedCharacters: pathAllowed),
              let location = license.location.addingPercentEncoding(withAllowedCharacters: pathAllowed),
              var components = URLComponents(
                string: "\(baseURL)/projects/\(project)/locations/\(location):fetchQuotaStatus"
              ) else {
            throw GeminiQuotaError.http(0, "invalid licence project or location")
        }
        components.queryItems = [URLQueryItem(name: "entitlement.userTier", value: license.userTier)]
        guard let url = components.url else { throw GeminiQuotaError.http(0, "invalid quota URL") }

        let response: QuotaStatusResponse = try await get(url, token: token)
        return (response.groups ?? [])
            .flatMap { $0.buckets ?? [] }
            .filter { $0.disabled != true }
            .map { bucket in
                QuotaWindow(
                    id: bucket.bucketId,
                    label: bucket.displayName ?? bucket.bucketId,
                    used: bucket.remainingFraction,
                    resetsAt: bucket.resetTime.flatMap(parseTimestamp)
                )
            }
    }

    private static func get<T: Decodable>(_ url: URL, token: String) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if status == 401 { throw GeminiQuotaError.signInExpired }
            throw GeminiQuotaError.http(status, GoogleErrorBody.message(in: data))
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Proto timestamps may carry up to nine fractional digits, more than
    /// ISO8601DateFormatter accepts; seconds are precise enough for a reset.
    private static func parseTimestamp(_ value: String) -> Date? {
        let wholeSeconds = value.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: wholeSeconds)
    }
}

enum GeminiQuotaError: Error {
    case noCredentials
    case unsupportedCredentials
    case signInExpired
    case http(Int, String)

    var message: String {
        switch self {
        case .noCredentials, .signInExpired:
            return "Run: gcloud auth application-default login"
        case .unsupportedCredentials:
            return "Application Default Credentials must be a user login"
        case let .http(status, detail):
            return "Google API \(status): \(detail)"
        }
    }
}

private enum GoogleErrorBody {
    private struct Envelope: Decodable {
        struct Detail: Decodable { let message: String? }
        let error: Detail?
    }

    static func message(in data: Data) -> String {
        let decoded = try? JSONDecoder().decode(Envelope.self, from: data)
        return decoded?.error?.message.map { String($0.prefix(160)) } ?? "unexpected response"
    }
}

private struct LicensesResponse: Decodable {
    let licenses: [License]?
}

private struct License: Decodable {
    let userTier: String
    let tierDisplayName: String?
    let projectId: String
    let location: String
}

private struct QuotaStatusResponse: Decodable {
    let groups: [QuotaGroup]?
}

private struct QuotaGroup: Decodable {
    let buckets: [QuotaBucket]?
}

private struct QuotaBucket: Decodable {
    let bucketId: String
    let displayName: String?
    /// Despite its name this is the consumed share: on 2026-12-06 it read 0.99992
    /// while generation answered 429 "Quota pool exhausted" and Google's usage
    /// page showed $2.42 of $2.50 spent. One side of a `remaining` oneof with
    /// `remainingAmount`, so absent means "not reported", not zero.
    let remainingFraction: Double?
    let resetTime: String?
    let disabled: Bool?
}
