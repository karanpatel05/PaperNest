import Foundation
import Network
import Observation
import PaperNestCore
import PaperNestExport
import PaperNestStore
#if canImport(Darwin)
import Darwin
#endif

/// A Wi-Fi transfer: a small web server on the local network, open only
/// while its screen is, that a computer's browser uses to add files to the
/// library and take documents and files from it.
///
/// **Who may use it** (`TransferAccess`): whoever types the code shown on the
/// device, or scans the QR code beside it, whose link hands the page the
/// same code to send (`TransferLink`); a session cookie (`HttpOnly`, `SameSite=Strict`) then carries the
/// token on every request. Connections are answered only from this device
/// and the local network's private and link-local addresses, never over
/// cellular, and only when `Host` names this device (against a web page
/// that points its own name at the device). No more than 16 at once.
///
/// **What it reads**: a request line and headers of 16 KB at most, sent
/// within 10 seconds; a body sized by `Content-Length` only (no chunked
/// bodies), with no 30-second gaps; an upload no larger than 4 GB and only
/// with room for it twice over (its copy here, and the library's). Routes
/// take an item's id, never a path. Every answer closes the connection.
///
/// **What it sends**: the page (`TransferPage`: its script and style as
/// files of their own, under a strict content security policy), the
/// library's items as JSON, and downloads as attachments that are never
/// sniffed or shown (documents as PDF through the exporter, keeping their
/// authors' limits; files as their own bytes).
///
/// Plain HTTP: anyone able to listen on the same network could read a
/// transfer. The screen says so.
@MainActor @Observable final class TransferServer {
    enum State: Equatable {
        case stopped
        case starting
        case running(port: UInt16)
        /// No private address to be reached at: not on Wi-Fi.
        case noNetwork
        case failed
    }

    struct Event: Identifiable, Equatable {
        enum Kind: Hashable {
            case received(String)
            case notAdded(String)
            case sent(String)
        }
        let id = UUID()
        let kind: Kind
    }

    static let maxConnections = 16
    static let maxUpload: Int64 = 4 * 1024 * 1024 * 1024
    static let cookieName = "papernest"

    private(set) var state: State = .stopped
    /// This device's addresses on the local network, the first to show.
    private(set) var addresses: [String] = []
    private(set) var events: [Event] = []
    /// Wrong codes typed since the transfer opened.
    private(set) var wrongCodes = 0
    var code: String { access.code }

    /// The address to open, while running and reachable.
    var shownAddress: String? {
        guard case .running(let port) = state, let address = addresses.first else { return nil }
        return "http://\(address):\(port)"
    }

    /// What the QR code carries, while there is an address to show: that
    /// address with the code as its fragment (`TransferLink`). A scanned
    /// link signs in through `/login` like a typed code.
    var link: String? { shownAddress.flatMap { TransferLink.link(address: $0, code: code) } }

    @ObservationIgnored private var access = TransferAccess()
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var open: [ObjectIdentifier: TransferConnection] = [:]
    @ObservationIgnored private let library: LibraryModel
    @ObservationIgnored private let queue = DispatchQueue(label: "PaperNest.transfer")
    /// Tests: answer on the loopback only, and show it.
    @ObservationIgnored private let loopbackOnly: Bool
    /// What this user's downloads may carry: the PaperNest mark a free user's
    /// export has, and whether the words are searchable (Pro). Asked as each
    /// document goes, so a subscription that lapsed mid-session counts.
    /// Replaced in tests, which have no subscription to ask.
    @ObservationIgnored var entitlements: @MainActor () -> (freeMark: Watermark?, searchable: Bool) = {
        (Watermark.freeExportMark, SubscriptionStore.shared.allows(.textExport))
    }

    init(library: LibraryModel, loopbackOnly: Bool = false) {
        self.library = library
        self.loopbackOnly = loopbackOnly
    }

    func start() {
        guard listener == nil else { return }
        state = .starting
        let parameters = NWParameters.tcp
        parameters.prohibitedInterfaceTypes = [.cellular]
        if loopbackOnly { parameters.requiredInterfaceType = .loopback }
        guard let listener = try? NWListener(using: parameters, on: .any) else {
            state = .failed
            return
        }
        self.listener = listener
        listener.stateUpdateHandler = Self.stateHandler(for: self)
        listener.newConnectionHandler = Self.connectionHandler(for: self, queue: queue)
        listener.start(queue: queue)
        let monitor = NWPathMonitor(prohibitedInterfaceTypes: [.cellular])
        monitor.pathUpdateHandler = Self.pathHandler(for: self)
        monitor.start(queue: queue)
        self.monitor = monitor
        refreshAddresses()
    }

    /// Stops listening, ends every connection and session, and makes a new
    /// code for next time.
    func stop() {
        listener?.cancel()
        listener = nil
        monitor?.cancel()
        monitor = nil
        for connection in open.values { connection.cancel() }
        open = [:]
        access = TransferAccess()
        state = .stopped
    }

    // MARK: Listener callbacks, made outside the main actor

    nonisolated private static func stateHandler(for server: TransferServer) -> @Sendable (NWListener.State) -> Void {
        { [weak server] state in
            Task { @MainActor in server?.listenerChanged(state) }
        }
    }

    nonisolated private static func connectionHandler(for server: TransferServer, queue: DispatchQueue)
        -> @Sendable (NWConnection) -> Void {
        { [weak server] connection in
            let peer = TransferConnection(connection, queue: queue)
            Task { @MainActor in
                guard let server else { return connection.cancel() }
                server.accept(peer)
            }
        }
    }

    nonisolated private static func pathHandler(for server: TransferServer) -> @Sendable (NWPath) -> Void {
        { [weak server] _ in
            Task { @MainActor in server?.refreshAddresses() }
        }
    }

    private func listenerChanged(_ change: NWListener.State) {
        switch change {
        case .ready:
            guard let port = listener?.port?.rawValue else { return }
            state = .running(port: port)
            refreshAddresses()
        case .failed:
            stop()
            state = .failed
        default:
            break
        }
    }

    private func refreshAddresses() {
        addresses = loopbackOnly ? ["127.0.0.1"] : Self.localAddresses()
        if case .running = state, addresses.isEmpty { state = .noNetwork }
        if state == .noNetwork, !addresses.isEmpty, let port = listener?.port?.rawValue { state = .running(port: port) }
    }

    /// This device's IPv4 addresses on the local network, Wi-Fi's first.
    nonisolated static func localAddresses() -> [String] {
        var found: [(name: String, address: String)] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0,
                              NI_NUMERICHOST) == 0 else { continue }
            let text = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard LocalNetwork.isLocal(text), !text.hasPrefix("127.") else { continue }
            found.append((String(cString: entry.pointee.ifa_name), text))
        }
        return found.sorted { ($0.name == "en0" ? 0 : 1, $0.name) < ($1.name == "en0" ? 0 : 1, $1.name) }.map(\.address)
    }

    // MARK: Connections

    private func accept(_ peer: TransferConnection) {
        guard case .running = state else { return peer.cancel() }
        guard open.count < Self.maxConnections else {
            peer.begin()
            return peer.respond(status: 503)
        }
        guard LocalNetwork.isLocal(peer.remoteHost) else {
            peer.begin()
            return peer.respond(status: 403)
        }
        open[ObjectIdentifier(peer)] = peer
        peer.onClose = { [weak self] in
            Task { @MainActor in self?.open[ObjectIdentifier(peer)] = nil }
        }
        peer.start { [weak self] head in
            Task { @MainActor in self?.route(head, for: peer) }
        }
    }

    /// The names a request may give in `Host`: this device's addresses and
    /// the loopback's.
    private var hostNames: Set<String> { Set(addresses).union(["localhost", "127.0.0.1", "::1"]) }

    private func route(_ head: HTTPRequestHead, for peer: TransferConnection) {
        guard let host = head.hostName, hostNames.contains(host) else { return peer.respond(status: 421) }
        let signedIn = access.isValid(head.cookie(Self.cookieName))
        switch (head.method, head.path) {
        case ("GET", "/"):
            peer.respond(status: 200, headers: Self.pageHeaders(type: "text/html; charset=utf-8"), body: TransferPage.html())
        case ("GET", "/app.js"):
            peer.respond(status: 200, headers: Self.pageHeaders(type: "text/javascript; charset=utf-8"),
                         body: Data(TransferPage.script.utf8))
        case ("GET", "/app.css"):
            peer.respond(status: 200, headers: Self.pageHeaders(type: "text/css; charset=utf-8"),
                         body: Data(TransferPage.style.utf8))
        case ("POST", "/login"):
            guard let length = head.contentLength, length <= 64 else { return peer.respond(status: 400) }
            peer.receiveBody(length: Int(length)) { [weak self] body in
                Task { @MainActor in self?.signIn(String(decoding: body, as: UTF8.self), for: peer) }
            }
        case ("GET", "/items"):
            guard signedIn else { return peer.respond(status: 401) }
            Task { await listItems(for: peer) }
        case ("POST", "/upload"):
            guard signedIn else { return peer.respond(status: 401) }
            receiveUpload(head, for: peer)
        case ("GET", let path) where path.hasPrefix("/download/"):
            guard signedIn else { return peer.respond(status: 401) }
            let id = ItemID(rawValue: String(path.dropFirst("/download/".count)))
            Task { await send(id, to: peer) }
        case (_, "/"), (_, "/login"), (_, "/items"), (_, "/upload"), (_, "/app.js"), (_, "/app.css"):
            peer.respond(status: 405)
        default:
            peer.respond(status: 404)
        }
    }

    private func signIn(_ attempt: String, for peer: TransferConnection) {
        switch access.enter(attempt, from: peer.remoteHost) {
        case .granted(let token):
            peer.respond(status: 200, headers: Self.jsonHeaders + [
                ("Set-Cookie", "\(Self.cookieName)=\(token); HttpOnly; SameSite=Strict; Path=/"),
            ], body: Data("{}".utf8))
        case .wrong(let left):
            wrongCodes += 1
            peer.respond(status: 403, headers: Self.jsonHeaders, body: Data("{\"left\":\(left)}".utf8))
        case .locked:
            wrongCodes += 1
            peer.respond(status: 429, headers: Self.jsonHeaders, body: Data("{}".utf8))
        }
    }

    private func listItems(for peer: TransferConnection) async {
        guard let store = library.session.environment?.store,
              let items = try? await store.items(in: .all) else { return peer.respond(status: 500) }
        let rows: [[String: Any]] = items.map { summary in
            var row: [String: Any] = ["id": summary.id.rawValue, "name": summary.item.name]
            if let file = summary.file {
                row["kind"] = "file"
                row["size"] = file.byteCount
            } else {
                row["kind"] = "document"
                row["pages"] = summary.pageCount
            }
            return row
        }
        let body = (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8)
        peer.respond(status: 200, headers: Self.jsonHeaders, body: body)
    }

    private func receiveUpload(_ head: HTTPRequestHead, for peer: TransferConnection) {
        guard let length = head.contentLength else { return peer.respond(status: 411) }
        guard length <= Self.maxUpload else { return peer.respond(status: 413) }
        let temporary = FileManager.default.temporaryDirectory
        let room = (try? temporary.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        guard room > length * 2 + 50_000_000 else { return peer.respond(status: 507) }
        let name = WebAddress.downloadFilename(head.query["name"] ?? "") ?? L10n.wifiUntitled
        let folder = temporary.appendingPathComponent("PaperNestTransfer-\(UUID().uuidString)", isDirectory: true)
        let file = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return peer.respond(status: 500)
        }
        peer.receiveFile(length: length, to: file) { [weak self] received in
            Task { @MainActor in
                guard let self, received else {
                    try? FileManager.default.removeItem(at: folder)
                    return
                }
                await self.add(file, named: name, folder: folder, for: peer)
            }
        }
    }

    private func add(_ file: URL, named name: String, folder: URL, for peer: TransferConnection) async {
        defer { try? FileManager.default.removeItem(at: folder) }
        guard let store = library.session.environment?.store,
              let inbox = try? await store.receivingFolder(named: L10n.receivedInbox) else {
            events.append(Event(kind: .notAdded(name)))
            return peer.respond(status: 500, headers: Self.jsonHeaders, body: Data("{}".utf8))
        }
        let outcome = await library.importDownload(file, into: inbox.id)
        let added: Bool
        switch outcome {
        case .saved, .needsPassword: added = true
        case .notAdded: added = false
        }
        events.append(Event(kind: added ? .received(name) : .notAdded(name)))
        peer.respond(status: added ? 200 : 422, headers: Self.jsonHeaders, body: Data("{}".utf8))
    }

    private func send(_ id: ItemID, to peer: TransferConnection) async {
        guard let env = library.session.environment,
              let summary = try? await env.store.items(in: .all).first(where: { $0.id == id }) else {
            return peer.respond(status: 404)
        }
        if let payload = summary.file {
            guard let record = try? await env.store.assetRecord(payload.assetID), record.availability == .local else {
                return peer.respond(status: 404)
            }
            let url = env.store.assets.url(for: payload.assetID, kind: record.kind)
            let name = payload.originalFilename.isEmpty ? summary.item.name : payload.originalFilename
            events.append(Event(kind: .sent(name)))
            return peer.sendFile(url, headers: Self.downloadHeaders(name: name), cleanup: {})
        }
        guard let pages = try? await env.store.pages(of: id), !pages.isEmpty,
              let output = try? await env.exporter.export(itemName: summary.item.name, pages: pages,
                                                          options: Self.downloadOptions(entitlements())),
              let file = output.files.first else { return peer.respond(status: 500) }
        let name = summary.item.name + ".pdf"
        events.append(Event(kind: .sent(name)))
        peer.sendFile(file, headers: Self.downloadHeaders(name: name), cleanup: { output.removeTemporaryFiles() })
    }

    /// A document downloaded over Wi-Fi is exported as the Export sheet
    /// would make it for this user: a PDF, with the PaperNest mark for a free
    /// user and the recognised words only for Pro. Without this a free user
    /// could take unmarked, searchable copies off the device this way.
    nonisolated static func downloadOptions(_ entitlements: (freeMark: Watermark?, searchable: Bool)) -> ExportOptions {
        var options = ExportOptions(format: .pdf, includesRecognizedText: entitlements.searchable)
        options.attribution = entitlements.freeMark
        return options
    }

    // MARK: Headers

    nonisolated static let common: [(String, String)] = [
        ("X-Content-Type-Options", "nosniff"),
        ("Referrer-Policy", "no-referrer"),
        ("Cache-Control", "no-store"),
    ]

    nonisolated static func pageHeaders(type: String) -> [(String, String)] {
        [("Content-Type", type),
         ("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; "
            + "img-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")] + common
    }

    nonisolated static let jsonHeaders: [(String, String)] = [("Content-Type", "application/json")] + common

    /// Saved, never shown: an uploaded web page downloaded again must not
    /// run on the device's own address.
    nonisolated static func downloadHeaders(name: String) -> [(String, String)] {
        [("Content-Type", "application/octet-stream"),
         ("Content-Disposition", TransferNames.attachment(name)),
         ("Content-Security-Policy", "sandbox")] + common
    }
}

/// One connection: its request read under limits on the transfer's queue,
/// and its answer sent from there, so large files never pass through the
/// main actor. Everything below runs on that one serial queue.
final class TransferConnection: @unchecked Sendable {
    static let headTimeout: TimeInterval = 10
    static let idleTimeout: TimeInterval = 30
    static let chunk = 256 * 1024

    private let connection: NWConnection
    private let queue: DispatchQueue
    private var buffer = Data()
    private var deadline: DispatchWorkItem?
    private var started = false
    private var finished = false
    /// Called once, when the connection has ended.
    var onClose: (@Sendable () -> Void)?

    // An upload being written.
    private var upload: FileHandle?
    private var uploadLength: Int64 = 0
    private var uploadWritten: Int64 = 0
    private var uploadDone: (@Sendable (Bool) -> Void)?

    // A file being sent.
    private var sending: FileHandle?
    private var sendingCleanup: (@Sendable () -> Void)?

    let remoteHost: String

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
        if case .hostPort(let host, _) = connection.endpoint {
            remoteHost = "\(host)"
        } else {
            remoteHost = ""
        }
    }

    /// Starts the connection without reading from it (to refuse it).
    func begin() {
        guard !started else { return }
        started = true
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        connection.start(queue: queue)
    }

    /// Starts reading the request's head; `headRead` gets it once read.
    func start(_ headRead: @escaping @Sendable (HTTPRequestHead) -> Void) {
        begin()
        queue.async { [self] in
            arm(Self.headTimeout, status: 408)
            readHead(headRead)
        }
    }

    private func readHead(_ headRead: @escaping @Sendable (HTTPRequestHead) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, complete, error in
            guard let self, !self.finished else { return }
            if let data { self.buffer.append(data) }
            switch HTTPRequestHead.read(self.buffer) {
            case .complete(let head, let bodyStart):
                self.deadline?.cancel()
                self.buffer = Data(self.buffer.dropFirst(bodyStart))
                headRead(head)
            case .refused(let status):
                self.respond(status: status)
            case .incomplete:
                if error != nil || complete { return self.cancel() }
                self.readHead(headRead)
            }
        }
    }

    /// A small body, read whole.
    func receiveBody(length: Int, _ done: @escaping @Sendable (Data) -> Void) {
        queue.async { [self] in
            arm(Self.idleTimeout, status: 408)
            readBody(length: length, done)
        }
    }

    private func readBody(length: Int, _ done: @escaping @Sendable (Data) -> Void) {
        if buffer.count >= length {
            deadline?.cancel()
            return done(Data(buffer.prefix(length)))
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: length - buffer.count) { [weak self] data, _, complete, error in
            guard let self, !self.finished else { return }
            if let data { self.buffer.append(data) }
            if self.buffer.count < length, error != nil || complete { return self.cancel() }
            self.arm(Self.idleTimeout, status: 408)
            self.readBody(length: length, done)
        }
    }

    /// A body of `length` bytes written to `file` as it arrives. `done` is
    /// told whether all of it came.
    func receiveFile(length: Int64, to file: URL, _ done: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            guard FileManager.default.createFile(atPath: file.path, contents: nil),
                  let handle = try? FileHandle(forWritingTo: file) else {
                respond(status: 500)
                return done(false)
            }
            upload = handle
            uploadLength = length
            uploadWritten = 0
            uploadDone = done
            let early = buffer
            buffer = Data()
            guard write(early) else { return endUpload(false, status: 500) }
            nextPiece()
        }
    }

    private func write(_ data: Data) -> Bool {
        guard let upload else { return false }
        let part = data.prefix(Int(min(Int64(data.count), uploadLength - uploadWritten)))
        guard (try? upload.write(contentsOf: part)) != nil else { return false }
        uploadWritten += Int64(part.count)
        return true
    }

    private func nextPiece() {
        if uploadWritten >= uploadLength { return endUpload(true, status: nil) }
        arm(Self.idleTimeout, status: 408)
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.chunk) { [weak self] data, _, complete, error in
            guard let self else { return }
            guard !self.finished else { return self.endUpload(false, status: nil) }
            if let data, !data.isEmpty, !self.write(data) { return self.endUpload(false, status: 500) }
            if self.uploadWritten < self.uploadLength, error != nil || complete {
                self.endUpload(false, status: nil)
                return self.cancel()
            }
            self.nextPiece()
        }
    }

    private func endUpload(_ received: Bool, status: Int?) {
        deadline?.cancel()
        try? upload?.close()
        upload = nil
        let done = uploadDone
        uploadDone = nil
        if let status { respond(status: status) }
        done?(received)
    }

    /// Answers and closes.
    func respond(status: Int, headers: [(String, String)] = TransferServer.common, body: Data = Data()) {
        queue.async { [self] in
            guard !finished else { return }
            let head = HTTPResponseHead.data(status: status, headers: headers, contentLength: Int64(body.count))
            connection.send(content: head + body, completion: .contentProcessed { [weak self] _ in self?.cancel() })
        }
    }

    /// Sends `file` a piece at a time, then closes and calls `cleanup`.
    func sendFile(_ file: URL, headers: [(String, String)], cleanup: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            guard !finished, let handle = try? FileHandle(forReadingFrom: file),
                  let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else {
                cleanup()
                return respond(status: 500)
            }
            sending = handle
            sendingCleanup = cleanup
            connection.send(content: HTTPResponseHead.data(status: 200, headers: headers, contentLength: Int64(size)),
                            completion: .contentProcessed { _ in })
            sendNext()
        }
    }

    private func sendNext() {
        guard !finished, let handle = sending, let data = try? handle.read(upToCount: Self.chunk), !data.isEmpty else {
            return endSending()
        }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.queue.async { error == nil ? self.sendNext() : self.endSending() }
        })
    }

    private func endSending() {
        try? sending?.close()
        sending = nil
        sendingCleanup?()
        sendingCleanup = nil
        cancel()
    }

    func cancel() {
        queue.async { [self] in
            guard !finished else { return }
            connection.cancel()
            close()
        }
    }

    private func close() {
        guard !finished else { return }
        finished = true
        deadline?.cancel()
        try? upload?.close()
        upload = nil
        if let done = uploadDone {
            uploadDone = nil
            done(false)
        }
        try? sending?.close()
        sending = nil
        sendingCleanup?()
        sendingCleanup = nil
        onClose?()
        onClose = nil
    }

    /// Answers `status` and closes unless something arrives within `seconds`.
    private func arm(_ seconds: TimeInterval, status: Int) {
        deadline?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.respond(status: status) }
        deadline = item
        queue.asyncAfter(deadline: .now() + seconds, execute: item)
    }
}
