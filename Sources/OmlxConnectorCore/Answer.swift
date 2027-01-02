import Foundation

/// The system ended a request and reported neither an answer nor an error.
public struct NoAnswer: Error {}

extension URLSession {

    /// What `data(for:)` does, without its trap. That method ends the program when the system
    /// reports neither an answer nor an error, which has happened after a redirect (#57). Here it
    /// is an error of this one request.
    public func answer(to request: URLRequest) async throws -> (Data, URLResponse) {
        let running = RunningTask()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                running.start(
                    dataTask(with: request) { data, response, error in
                        continuation.resume(with: Self.outcome(data, response, error))
                    })
            }
        } onCancel: {
            running.cancel()
        }
    }

    public static func outcome(
        _ data: Data?, _ response: URLResponse?, _ error: Error?
    ) -> Result<(Data, URLResponse), Error> {
        if let error { return .failure(error) }
        guard let response else { return .failure(NoAnswer()) }
        return .success((data ?? Data(), response))
    }
}

/// The task of one request, so that cancelling the request stops it, whichever comes first.
private final class RunningTask: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var isCancelled = false

    func start(_ task: URLSessionTask) {
        lock.withLock {
            self.task = task
            if isCancelled { task.cancel() }
        }
        task.resume()
    }

    func cancel() {
        lock.withLock {
            isCancelled = true
            task?.cancel()
        }
    }
}
