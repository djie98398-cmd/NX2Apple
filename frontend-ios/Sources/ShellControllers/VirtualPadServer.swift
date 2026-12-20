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

/// Dual listener for the wireless phone gamepad: a plain HTTP server (the diagnostic page) and a WebSocket server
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
            body = Data(Self.diagnosticPage(webSocketPort: activeWebSocketPort).utf8)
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

    // MARK: Diagnostic page

    /// The minimal H5 page served on the HTTP port for bring-up (the next step replaces it with the real pad UI):
    /// shows the connection state and slot and has A/B/X/Y, the D-pad and both sticks for testing the wire.
    static func diagnosticPage(webSocketPort: UInt16) -> String {
        pageTemplate.replacingOccurrences(of: "__WS_PORT__", with: String(webSocketPort))
    }

    private static let pageTemplate = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover,user-scalable=no">
<title>NX2Apple 手机手柄（诊断）</title>
<style>
:root{color-scheme:dark}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{margin:0;background:#0e0e10;color:#fff2d6;font:15px/1.4 system-ui,-apple-system,"PingFang SC",sans-serif;min-height:100vh;display:flex;flex-direction:column;padding:12px;gap:10px;user-select:none;-webkit-user-select:none}
header{display:flex;justify-content:space-between;align-items:center;gap:10px;font-weight:700}
#status{font-weight:500;color:#9aa0a6;font-size:13px;text-align:right}
.row{display:flex;gap:8px}
input{flex:1;min-width:0;background:#1b1b1f;border:1px solid #33343a;border-radius:10px;color:inherit;padding:10px;font:inherit}
button{background:#1b1b1f;border:1px solid #33343a;border-radius:10px;color:inherit;padding:10px 14px;font:inherit}
button.on{background:#ffeecb;color:#111;border-color:#ffeecb}
.pad{display:flex;gap:12px;align-items:center;justify-content:space-between;flex:1;min-height:220px}
.stick{width:132px;height:132px;border-radius:50%;background:#1b1b1f;border:1px solid #33343a;position:relative;touch-action:none;flex:none}
.stick i{position:absolute;left:50%;top:50%;width:52px;height:52px;margin:-26px 0 0 -26px;border-radius:50%;background:#ffeecb;opacity:.9}
.keys{display:flex;flex-direction:column;gap:12px;align-items:center}
.faces{display:grid;grid-template-columns:repeat(3,56px);grid-template-rows:repeat(3,56px);gap:6px}
.faces button{width:56px;height:56px;border-radius:50%;padding:0;font-weight:700}
.dpad{display:grid;grid-template-columns:repeat(3,48px);grid-template-rows:repeat(3,48px);gap:4px}
.dpad button{width:48px;height:48px;padding:0;border-radius:12px}
.faces .a{grid-area:2/3}.faces .b{grid-area:3/2}.faces .x{grid-area:1/2}.faces .y{grid-area:2/1}
.dpad .up{grid-area:1/2}.dpad .left{grid-area:2/1}.dpad .right{grid-area:2/3}.dpad .down{grid-area:3/2}
.shoulders{display:flex;gap:8px}
.shoulders button{flex:1}
</style>
</head>
<body>
<header><span>NX2Apple 手机手柄</span><span id="status">未连接</span></header>
<div class="row">
  <input id="name" maxlength="24" placeholder="昵称">
  <input id="pin" inputmode="numeric" maxlength="4" placeholder="PIN（可选）">
  <button id="join">加入房间</button>
</div>
<div class="shoulders">
  <button data-bit="64" data-name="L">L</button>
  <button data-bit="256" data-name="ZL">ZL</button>
  <button data-bit="512" data-name="ZR">ZR</button>
  <button data-bit="128" data-name="R">R</button>
</div>
<div class="pad">
  <div class="stick" id="stickL"><i></i></div>
  <div class="keys">
    <div class="dpad">
      <button class="up" data-bit="8192" data-name="Up">▲</button>
      <button class="left" data-bit="4096" data-name="Left">◀</button>
      <button class="right" data-bit="16384" data-name="Right">▶</button>
      <button class="down" data-bit="32768" data-name="Down">▼</button>
    </div>
    <div class="faces">
      <button class="x" data-bit="4" data-name="X">X</button>
      <button class="a" data-bit="1" data-name="A">A</button>
      <button class="y" data-bit="8" data-name="Y">Y</button>
      <button class="b" data-bit="2" data-name="B">B</button>
    </div>
  </div>
  <div class="stick" id="stickR"><i></i></div>
</div>
<div class="row">
  <button data-bit="2048" data-name="Minus">−</button>
  <button data-bit="1024" data-name="Plus">+</button>
  <button data-bit="16" data-name="LS">LS</button>
  <button data-bit="32" data-name="RS">RS</button>
</div>
<script>
(function(){
  var WS_PORT = __WS_PORT__;
  var buttons = 0, lx = 0, ly = 0, rx = 0, ry = 0, rtt = null;
  var ws = null, joined = false, slot = 0, dirty = true, lastPing = 0, pingSent = 0, pingSeq = 0, reconnectTimer = null;
  var statusEl = document.getElementById('status');
  function setStatus(t){ statusEl.textContent = t; }
  function joinPayload(){
    return JSON.stringify({type:'join', pin: document.getElementById('pin').value.trim(), name: document.getElementById('name').value.trim()});
  }
  function connect(){
    if (ws && (ws.readyState === 0 || ws.readyState === 1)) return;
    setStatus('连接中…');
    ws = new WebSocket('ws://' + location.hostname + ':' + WS_PORT + '/');
    ws.onopen = function(){ joined = false; ws.send(joinPayload()); };
    ws.onmessage = function(ev){
      var m; try { m = JSON.parse(ev.data); } catch (e) { return; }
      if (m.type === 'welcome') { joined = true; slot = m.slot; setStatus('已加入 · P' + slot + (m.locked ? ' · 房间已锁定' : '')); dirty = true; }
      else if (m.type === 'pong') { if (pingSent) { rtt = Math.max(0, Math.round(performance.now() - pingSent)); pingSent = 0; } }
      else if (m.type === 'kicked') { joined = false; setStatus('已被移出：' + (m.reason || '')); ws.close(); }
      else if (m.type === 'error') { setStatus('错误：' + (m.message || m.code || '')); }
    };
    ws.onclose = function(){ joined = false; setStatus('已断开，重连中…'); clearTimeout(reconnectTimer); reconnectTimer = setTimeout(connect, 1500); };
    ws.onerror = function(){};
  }
  document.getElementById('join').addEventListener('click', function(){
    if (ws && ws.readyState === 1) { ws.send(joinPayload()); } else { connect(); }
  });
  function sendState(){
    if (!ws || ws.readyState !== 1 || !joined) return;
    var msg = {type:'state', buttons: buttons, lx: lx, ly: ly, rx: rx, ry: ry};
    if (rtt !== null) msg.rtt = rtt;
    ws.send(JSON.stringify(msg));
  }
  setInterval(function(){
    var now = performance.now();
    if (ws && ws.readyState === 1 && joined) {
      if (dirty) { dirty = false; sendState(); }
      if (now - lastPing > 800) { lastPing = now; pingSent = now; ws.send(JSON.stringify({type:'ping', id: ++pingSeq})); }
    }
  }, 33);
  Array.prototype.forEach.call(document.querySelectorAll('[data-bit]'), function(el){
    var bit = parseInt(el.dataset.bit, 10);
    function down(e){ e.preventDefault(); buttons |= bit; el.classList.add('on'); dirty = true; }
    function up(e){ e.preventDefault(); buttons &= ~bit; el.classList.remove('on'); dirty = true; }
    el.addEventListener('pointerdown', down);
    el.addEventListener('pointerup', up);
    el.addEventListener('pointercancel', up);
    el.addEventListener('pointerleave', up);
    el.addEventListener('contextmenu', function(e){ e.preventDefault(); });
  });
  function bindStick(el, setter){
    var knob = el.querySelector('i'); var active = null;
    function move(e){
      if (active === null || e.pointerId !== active) return;
      var r = el.getBoundingClientRect(), cx = r.left + r.width / 2, cy = r.top + r.height / 2, R = r.width / 2 - 10;
      var dx = e.clientX - cx, dy = e.clientY - cy, d = Math.hypot(dx, dy);
      if (d > R) { dx *= R / d; dy *= R / d; }
      knob.style.transform = 'translate(' + dx + 'px,' + dy + 'px)';
      setter(Math.max(-1, Math.min(1, dx / R)), Math.max(-1, Math.min(1, -dy / R)));
      dirty = true;
    }
    function end(e){ if (active === null || e.pointerId !== active) return; active = null; knob.style.transform = ''; setter(0, 0); dirty = true; }
    el.addEventListener('pointerdown', function(e){ e.preventDefault(); active = e.pointerId; try { el.setPointerCapture(e.pointerId); } catch (err) {} move(e); });
    el.addEventListener('pointermove', move);
    el.addEventListener('pointerup', end);
    el.addEventListener('pointercancel', end);
    el.addEventListener('lostpointercapture', end);
  }
  bindStick(document.getElementById('stickL'), function(x, y){ lx = x; ly = y; });
  bindStick(document.getElementById('stickR'), function(x, y){ rx = x; ry = y; });
  window.addEventListener('beforeunload', function(){ if (ws && ws.readyState === 1) ws.send(JSON.stringify({type:'leave'})); });
  connect();
})();
</script>
</body>
</html>
"""#
}
