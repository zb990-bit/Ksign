import Foundation

/// One re-resolution budget for the original share link and every replacement IPA transfer.
/// Owned and called on the main queue.
final class ShareDownloadRetry {
    typealias Resolve = (URL, TimeInterval, @escaping (Result<URL, Error>) -> Void) -> (() -> Void)

    static let maximumAttempts = 10
    // Allow ten 8-second lookups plus capped backoff, even when each lookup times out.
    private static let maximumDuration: TimeInterval = 100
    private static let initialTimeout: TimeInterval = 12
    private static let perAttemptTimeout: TimeInterval = 8

    let shareURL: URL
    private let resolve: Resolve
    private var attempts = 0
    private var startedAt: TimeInterval?
    private var failedHosts: Set<String> = []
    private var resolution: UUID?
    private var activeAttempt: UUID?
    private var cancelResolution: (() -> Void)?

    var hasRetried: Bool { startedAt != nil }

    init?(shareURL: URL, resolve: @escaping Resolve) {
        guard Self.supports(shareURL) else { return nil }
        self.shareURL = shareURL
        self.resolve = resolve
    }

    static func supports(_ url: URL) -> Bool {
        isSecure(url) && isShareLink(url)
    }

    static func isShareLink(_ url: URL) -> Bool {
        host(of: url) == "pan.kyzspage.cn"
    }

    static func backgroundShareURL(from url: URL) -> URL? {
        if supports(url) { return url }
        guard url.scheme?.lowercased() == "http", isShareLink(url),
              url.user == nil, url.password == nil, url.port == nil || url.port == 80,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = "https"
        components.port = nil
        return components.url
    }

    static func isSecure(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
            && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    private static func host(of url: URL) -> String? {
        url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    func hasFailedHost(_ url: URL) -> Bool {
        Self.host(of: url).map { failedHosts.contains($0) } ?? false
    }

    static func isCertificateFailure(_ error: NSError) -> Bool {
        guard error.domain == NSURLErrorDomain else { return false }
        switch URLError.Code(rawValue: error.code) {
        case .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return true
        default:
            return false
        }
    }

    /// The first lookup does not consume the re-resolution budget after a TLS failure.
    func resolveInitial(completion: @escaping (Result<URL, Error>) -> Void) {
        guard resolution == nil else { return }
        let token = UUID()
        resolution = token
        cancelResolution = resolve(shareURL, Self.initialTimeout) { [weak self] result in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.resolution == token else { return }
                self.resolution = nil
                self.cancelResolution = nil
                completion(result.flatMap { url in
                    Self.isSecure(url) ? .success(url) : .failure(URLError(.secureConnectionFailed))
                })
            }
        }
    }

    @discardableResult
    func retry(error: NSError, failedURL: URL?, previousURL: URL? = nil, completion: @escaping (URL?) -> Void) -> Bool {
        let failed = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            ?? (error.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap { URL(string: $0) }
            ?? failedURL
        guard Self.isCertificateFailure(error), resolution == nil, attempts < Self.maximumAttempts,
              let failed, let failedHost = Self.host(of: failed),
              failedHost != Self.host(of: shareURL) else { return false }

        if startedAt == nil { startedAt = ProcessInfo.processInfo.systemUptime }
        guard remainingDuration > 0 else { return false }
        failedHosts.insert(failedHost)
        let token = UUID()
        resolution = token
        resolveNext(token: token, previousURL: previousURL, completion: completion)
        return true
    }

    private var remainingDuration: TimeInterval {
        guard let startedAt else { return 0 }
        return Self.maximumDuration - (ProcessInfo.processInfo.systemUptime - startedAt)
    }

    private func resolveNext(token: UUID, previousURL: URL?, completion: @escaping (URL?) -> Void) {
        let delay = attempts == 0 ? 0 : min(2, 0.25 * pow(2, Double(attempts - 1)))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.resolution == token else { return }
            let timeout = min(Self.perAttemptTimeout, self.remainingDuration)
            guard self.attempts < Self.maximumAttempts, timeout > 0 else {
                self.resolution = nil
                completion(nil)
                return
            }
            self.attempts += 1
            let attempt = UUID()
            self.activeAttempt = attempt
            self.cancelResolution = self.resolve(self.shareURL, timeout) { [weak self] result in
                self?.handleCandidate(try? result.get(), token: token, attempt: attempt, previousURL: previousURL, completion: completion)
            }
        }
    }

    private func handleCandidate(_ candidate: URL?, token: UUID, attempt: UUID, previousURL: URL?, completion: @escaping (URL?) -> Void) {
        // Keep resolver callbacks asynchronous, including those from test or cached resolvers.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.resolution == token, self.activeAttempt == attempt else { return }
            self.activeAttempt = nil
            self.cancelResolution = nil
            // A new signature or query string alone is not a different TLS endpoint.
            if let candidate, Self.isSecure(candidate), !self.hasFailedHost(candidate),
               Self.host(of: candidate) != Self.host(of: self.shareURL),
               candidate != previousURL, self.remainingDuration > 0 {
                self.resolution = nil
                completion(candidate)
            } else if self.attempts < Self.maximumAttempts, self.remainingDuration > 0 {
                self.resolveNext(token: token, previousURL: previousURL, completion: completion)
            } else {
                self.resolution = nil
                completion(nil)
            }
        }
    }

    func cancel() {
        resolution = nil
        activeAttempt = nil
        cancelResolution?()
        cancelResolution = nil
    }
}
