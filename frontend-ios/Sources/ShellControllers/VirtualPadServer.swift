import Foundation
import Network

/// What the transport tells the manager. Delivered on the manager's main actor, in arrival order per connection.
public enum VirtualPadServerEvent: Sendable {
    case message(connection: UInt64, data: Data)
    case closed(connection: UInt64)
    case failed(String)
}

public enum VirtualPadServerError: LocalizedError {
    case invalidPort

    public var errorDescription: String? {
        switch self {
        case .invalidPort: return "Invalid port number."
        }
    }
}

/// Dual listener for the wireless phone gamepad: a plain HTTP server (serves the offline H5 pad page) and a WebSocket server
/// (the control channel), both on Network.framework. Pure transport: connections are numbered, parsed by the manager;
/// every callback runs on one serial queue and only `send`/`close`/`stop` are called from outside.
public final class VirtualPadServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.nxnative.virtualpad", qos: .userInteractive)
    private let lock = NSLock()
    private var httpListener: NWListener?
    private var webSocketListener: NWListener?
    private var connections: [UInt64: NWConnection] = [:]
    private var nextConnectionID: UInt64 = 1
    private var httpBuffers: [ObjectIdentifier: Data] = [:]
    private var activeWebSocketPort: UInt16 = VirtualPadProtocol.defaultWebSocketPort
    /// Set before `start`, read on the transport queue.
    public var onEvent: (@Sendable (VirtualPadServerEvent) -> Void)?

    public init() {}

    // MARK: Lifecycle

    public func start(httpPort: UInt16, webSocketPort: UInt16) throws {
        stop()
        guard let httpEndpointPort = NWEndpoint.Port(rawValue: httpPort),
              let wsEndpointPort = NWEndpoint.Port(rawValue: webSocketPort) else {
            throw VirtualPadServerError.invalidPort
        }
        activeWebSocketPort = webSocketPort

        let httpParameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        httpParameters.allowLocalEndpointReuse = true
        let http = try NWListener(using: httpParameters, on: httpEndpointPort)
        http.newConnectionHandler = { [weak self] connection in self?.acceptHTTP(connection) }
        http.stateUpdateHandler = { [weak self] state in self?.listenerStateChanged(state, label: "HTTP") }

        let wsParameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        wsParameters.allowLocalEndpointReuse = true
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true
        wsOptions.maximumMessageSize = 64 * 1024
        wsParameters.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)
        let ws = try NWListener(using: wsParameters, on: wsEndpointPort)
        ws.newConnectionHandler = { [weak self] connection in self?.acceptWebSocket(connection) }
        ws.stateUpdateHandler = { [weak self] state in self?.listenerStateChanged(state, label: "WebSocket") }

        lock.lock()
        httpListener = http
        webSocketListener = ws
        lock.unlock()
        http.start(queue: queue)
        ws.start(queue: queue)
    }

    public func stop() {
        lock.lock()
        let http = httpListener
        let ws = webSocketListener
        let live = Array(connections.values)
        httpListener = nil
        webSocketListener = nil
        connections.removeAll()
        lock.unlock()
        http?.stateUpdateHandler = nil
        ws?.stateUpdateHandler = nil
        http?.cancel()
        ws?.cancel()
        for connection in live {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
        queue.sync { httpBuffers.removeAll() }
    }

    // MARK: Sending

    /// Sends one text frame to a WebSocket connection. Safe from any thread.
    public func send(_ text: String, to connectionID: UInt64) {
        lock.lock()
        let connection = connections[connectionID]
        lock.unlock()
        guard let connection, let data = text.data(using: .utf8) else { return }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "ws.text", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    /// Closes a WebSocket after a short delay so the last frame (welcome, kicked) can leave first.
    public func close(_ connectionID: UInt64, after delay: TimeInterval = 0.08) {
        lock.lock()
        let connection = connections[connectionID]
        lock.unlock()
        guard let connection else { return }
        queue.asyncAfter(deadline: .now() + delay) { connection.cancel() }
    }

    // MARK: WebSocket

    private func acceptWebSocket(_ connection: NWConnection) {
        lock.lock()
        let id = nextConnectionID
        nextConnectionID += 1
        connections[id] = connection
        lock.unlock()
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receiveWebSocket(on: connection, id: id)
            case .failed, .cancelled:
                self.forget(id)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receiveWebSocket(on connection: NWConnection, id: UInt64) {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self else { return }
            var closed = false
            if let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                switch metadata.opcode {
                case .text, .binary:
                    if let data, !data.isEmpty { self.onEvent?(.message(connection: id, data: data)) }
                case .close:
                    closed = true
                default:
                    break
                }
            } else if let data, !data.isEmpty {
                self.onEvent?(.message(connection: id, data: data))
            }
            if error != nil || closed {
                connection.cancel()
                return
            }
            self.receiveWebSocket(on: connection, id: id)
        }
    }

    private func forget(_ id: UInt64) {
        lock.lock()
        let existed = connections.removeValue(forKey: id) != nil
        lock.unlock()
        if existed { onEvent?(.closed(connection: id)) }
    }

    // MARK: HTTP

    private func acceptHTTP(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receiveHTTP(on: connection)
            case .failed, .cancelled:
                self.httpBuffers.removeValue(forKey: key)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receiveHTTP(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let key = ObjectIdentifier(connection)
            if let data { self.httpBuffers[key, default: Data()].append(data) }
            let buffer = self.httpBuffers[key] ?? Data()
            if let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
                self.httpBuffers.removeValue(forKey: key)
                let response = self.httpResponse(forRequestHead: head)
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                return
            }
            if error != nil || isComplete || buffer.count > 64 * 1024 {
                self.httpBuffers.removeValue(forKey: key)
                connection.cancel()
                return
            }
            self.receiveHTTP(on: connection)
        }
    }

    private func httpResponse(forRequestHead head: String) -> Data {
        let requestLine = head.components(separatedBy: "\r\n").first ?? ""
        let parts = requestLine.split(separator: " ")
        let method = parts.count > 0 ? String(parts[0]).uppercased() : "GET"
        let target = parts.count > 1 ? String(parts[1]) : "/"
        let path = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"

        if path == "/favicon.ico" {
            return Data("HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
        }
        let status: String
        let contentType: String
        let body: Data
        if method != "GET" && method != "HEAD" {
            status = "405 Method Not Allowed"
            contentType = "text/plain; charset=utf-8"
            body = Data("Method Not Allowed\n".utf8)
        } else if path == "/healthz" {
            status = "200 OK"
            contentType = "text/plain; charset=utf-8"
            body = Data("ok\n".utf8)
        } else {
            status = "200 OK"
            contentType = "text/html; charset=utf-8"
            body = Data(VirtualPadWebAssets.page(webSocketPort: activeWebSocketPort).utf8)
        }
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        return response
    }

    private func listenerStateChanged(_ state: NWListener.State, label: String) {
        switch state {
        case .failed(let error):
            onEvent?(.failed("\(label): \(error.localizedDescription)"))
        case .waiting(let error):
            onEvent?(.failed("\(label): \(error.localizedDescription)"))
        default:
            break
        }
    }

    // MARK: Local IPv4 addresses

    /// The device's current LAN IPv4 addresses: Wi-Fi (`en*`) first, then hotspot/bridge interfaces, then the rest.
    public static func lanIPv4Addresses() -> [String] {
        var found: [(name: String, address: String)] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let pointer = cursor {
            defer { cursor = pointer.pointee.ifa_next }
            let flags = pointer.pointee.ifa_flags
            guard flags & UInt32(IFF_UP) != 0, flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            guard let address = pointer.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(address.pointee.sa_len)
            guard getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(cString: host)
            guard !text.isEmpty, !text.hasPrefix("169.254."), !text.hasPrefix("0.") else { continue }
            found.append((String(cString: pointer.pointee.ifa_name), text))
        }
        func rank(_ name: String) -> Int {
            if name.hasPrefix("en") { return 0 }
            if name.hasPrefix("bridge") { return 1 }
            if name.hasPrefix("pdp_ip") { return 3 }
            return 2
        }
        let ordered = found.sorted { lhs, rhs in
            let l = rank(lhs.name), r = rank(rhs.name)
            return l == r ? lhs.address < rhs.address : l < r
        }
        var seen = Set<String>()
        var out: [String] = []
        for item in ordered where seen.insert(item.address).inserted { out.append(item.address) }
        return out
    }
}
