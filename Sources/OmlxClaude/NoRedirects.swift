import Foundation
import OmlxConnectorCore

/// The session of the preflight. It follows no redirect: the request can carry the API key, and
/// the address that was checked is the only one it may go to. A redirect then shows up as its
/// own status code, and the launch stops with "no oMLX server".
final class NoRedirects: NSObject, URLSessionTaskDelegate {

    static func session(for base: URL) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        // An empty dictionary means "no proxy". An automatic proxy configuration can name one
        // for this machine too, and that would carry the key to another.
        if LoopbackPolicy.isLoopback(LoopbackPolicy.writtenHost(of: base) ?? "") {
            configuration.connectionProxyDictionary = [:]
        }
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
