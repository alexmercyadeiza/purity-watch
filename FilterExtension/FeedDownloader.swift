import Foundation

/// Bounded HTTPS-only downloads; no cookies, credentials, cache, or browsing data.
final class FeedDownloader: NSObject, URLSessionDataDelegate {
    private let source: AdultFeed
    private var bytes = Data()
    private var failure: Error?
    private var session: URLSession?
    private let completion: (Result<Data, Error>) -> Void
    init(source: AdultFeed, completion: @escaping (Result<Data, Error>) -> Void) {
        self.source = source; self.completion = completion
    }
    func start() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 180
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        var request = URLRequest(url: source.url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("PurityWatch/0.3 (daily adult-domain updates)", forHTTPHeaderField: "User-Agent")
        session?.dataTask(with: request).resume()
    }
    func cancel() { session?.invalidateAndCancel() }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard request.url?.scheme == "https", request.url?.host == source.url.host else {
            failure = FeedFailure("\(source.title) redirected outside its approved HTTPS host.")
            completionHandler(nil); return
        }
        completionHandler(request)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.url?.scheme == "https", response.url?.host == source.url.host,
              response.expectedContentLength <= FeedParser.maximumBytes else {
            failure = FeedFailure("\(source.title) returned an unsuccessful or oversized response.")
            completionHandler(.cancel); return
        }
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard bytes.count + data.count <= FeedParser.maximumBytes else {
            failure = FeedFailure("\(source.title) exceeded the download size limit.")
            dataTask.cancel(); return
        }
        bytes.append(data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Result<Data, Error> = (failure ?? error).map { .failure($0) } ?? .success(bytes)
        session.finishTasksAndInvalidate()
        self.session = nil
        completion(result)
    }
}
