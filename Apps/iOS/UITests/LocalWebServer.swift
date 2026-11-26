import Foundation
import Network

/// A web server on the loopback interface, for UI tests that open web pages
/// without the internet: fixed pages over plain HTTP, on a port the system
/// picks (every simulator shares the Mac's network, so a fixed port would
/// collide with another session's run).
final class LocalWebServer: @unchecked Sendable {
    struct Page {
        let type: String
        let body: Data
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "PaperNest.LocalWebServer")
    private let pages: [String: Page]
    /// Paths asked for, in order: what the app actually loaded.
    private let lock = NSLock()
    private var served: [String] = []

    init(pages: [String: Page]) throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters, on: .any)
        self.pages = pages
    }

    var requests: [String] { lock.withLock { served } }

    /// Starts listening; the port it got.
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            let once = Once(continuation)
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: once.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error): once.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, _, _ in
            guard let self else { return connection.cancel() }
            let request = String(decoding: data ?? Data(), as: UTF8.self)
            let path = request.split(separator: " ", maxSplits: 2).dropFirst().first.map(String.init) ?? "/"
            self.lock.withLock { self.served.append(path) }
            let page = self.pages[path]
            let body = page?.body ?? Data("Not found".utf8)
            var head = "HTTP/1.1 \(page == nil ? "404 Not Found" : "200 OK")\r\n"
            head += "Content-Type: \(page?.type ?? "text/plain")\r\n"
            head += "Content-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    /// Resumes a continuation once, whatever the listener reports after.
    private final class Once: @unchecked Sendable {
        private var continuation: CheckedContinuation<UInt16, Error>?
        private let lock = NSLock()
        init(_ continuation: CheckedContinuation<UInt16, Error>) { self.continuation = continuation }
        func resume(returning port: UInt16) { take()?.resume(returning: port) }
        func resume(throwing error: Error) { take()?.resume(throwing: error) }
        private func take() -> CheckedContinuation<UInt16, Error>? {
            lock.withLock { defer { continuation = nil }; return continuation }
        }
    }
}
