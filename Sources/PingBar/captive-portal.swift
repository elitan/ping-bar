import Foundation

enum CaptivePortal {
    static let testURL = URL(string: "http://captive.apple.com/hotspot-detect.html")!

    private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        static let shared = NoRedirectDelegate()

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 5
        return URLSession(configuration: config, delegate: NoRedirectDelegate.shared, delegateQueue: nil)
    }()

    /// Returns the login page if the network intercepts Apple's connectivity check, otherwise nil
    /// (including when there's no connection at all).
    static func loginURL() async -> URL? {
        var request = URLRequest(url: testURL)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }

        let body = String(decoding: data, as: UTF8.self)
        return detectLoginURL(
            statusCode: http.statusCode,
            locationHeader: http.value(forHTTPHeaderField: "Location"),
            body: body,
            finalURL: http.url
        )
    }

    static func detectLoginURL(statusCode: Int, locationHeader: String?, body: String, finalURL: URL?) -> URL? {
        if (300..<400).contains(statusCode) {
            if let locationHeader, let redirected = URL(string: locationHeader, relativeTo: finalURL ?? testURL)?.absoluteURL {
                return redirected
            }
            return finalURL ?? testURL
        }
        if statusCode == 200 && body.range(of: "<title>success</title>", options: .caseInsensitive) != nil {
            return nil
        }
        return finalURL ?? testURL
    }
}
