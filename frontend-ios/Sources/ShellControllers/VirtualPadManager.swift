import Foundation
import GameController
import Observation
import ShellUI

/// State of the running game framework's pad hooks, as ShellMain.m reports it (`dm_shell_pad_state`).
public enum VirtualPadInjectionState: Int32, Sendable {
    case none = 0
    /// dm_pad_set_player / dm_pad_players resolved on the running framework; direct writes reach hle_hid.c.
    case ready = 1
    /// A game is running, its framework exports no pad hooks and the GCController compatibility proxy failed.
    case unsupported = 2
    /// A game is running without exported hooks; joined phones are published as virtual GCControllers
    /// (VirtualGCControllerProxy.m, ShellMain.m `dm_shell_vpad_*`).
    case proxy = 3
}

#if os(iOS)
// Implemented in frontend-ios/Shell/App/ShellMain.m (declared in ShellEngine.h): the app target links these in, the
// package module only sees the symbols. Simulator and macOS builds (swift test, ShellDemo) never link ShellMain.m.
@_silgen_name("dm_shell_pad_state")
private func dm_shell_pad_state() -> Int32
@_silgen_name("dm_shell_pad_set_player")
private func dm_shell_pad_set_player(_ slot: Int32, _ buttons: UInt64, _ lx: Int32, _ ly: Int32, _ rx: Int32, _ ry: Int32) -> Bool
@_silgen_name("dm_shell_pad_set_players")
private func dm_shell_pad_set_players(_ mask: UInt32) -> Bool
@_silgen_name("dm_shell_vpad_set")
private func dm_shell_vpad_set(_ slot: Int32, _ connected: Int32, _ buttons: UInt64, _ lx: Int32, _ ly: Int32, _ rx: Int32, _ ry: Int32)
@_silgen_name("dm_shell_vpad_diag")
private func dm_shell_vpad_diag(_ active: UnsafeMutablePointer<Int32>?, _ allocated: UnsafeMutablePointer<Int32>?,
                                _ queries: UnsafeMutablePointer<UInt64>?, _ handlers: UnsafeMutablePointer<Int32>?,
                                _ calls: UnsafeMutablePointer<UInt64>?)
@_silgen_name("dm_shell_vpad_events")
private func dm_shell_vpad_events(_ buf: UnsafeMutablePointer<CChar>?, _ bufLen: Int32) -> Int32
@_silgen_name("dm_shell_vpad_set_activate_hook")
private func dm_shell_vpad_set_activate_hook(_ hook: (@convention(c) () -> Void)?)

/// Called synchronously by dm_shell_vpad_activate() (VirtualGCControllerProxy.m) once the proxy is live, on the main
/// thread inside dm_shell_start_game: publishes every already-joined phone without waiting for the 0.4 s tick.
private func vpadActivateHook() {
    if Thread.isMainThread {
        MainActor.assumeIsolated { VirtualPadManager.shared.proxyDidActivate() }
    } else {
        Task { @MainActor in VirtualPadManager.shared.proxyDidActivate() }
    }
}
#else
private func dm_shell_pad_state() -> Int32 { VirtualPadInjectionState.none.rawValue }
private func dm_shell_pad_set_player(_ slot: Int32, _ buttons: UInt64, _ lx: Int32, _ ly: Int32, _ rx: Int32, _ ry: Int32) -> Bool { false }
private func dm_shell_pad_set_players(_ mask: UInt32) -> Bool { false }
private func dm_shell_vpad_set(_ slot: Int32, _ connected: Int32, _ buttons: UInt64, _ lx: Int32, _ ly: Int32, _ rx: Int32, _ ry: Int32) {}
private func dm_shell_vpad_diag(_ active: UnsafeMutablePointer<Int32>?, _ allocated: UnsafeMutablePointer<Int32>?,
                                _ queries: UnsafeMutablePointer<UInt64>?, _ handlers: UnsafeMutablePointer<Int32>?,
                                _ calls: UnsafeMutablePointer<UInt64>?) {
    active?.pointee = 0
    allocated?.pointee = 0
    queries?.pointee = 0
    handlers?.pointee = 0
    calls?.pointee = 0
}
private func dm_shell_vpad_events(_ buf: UnsafeMutablePointer<CChar>?, _ bufLen: Int32) -> Int32 { 0 }
private func dm_shell_vpad_set_activate_hook(_ hook: (@convention(c) () -> Void)?) {}
private func vpadActivateHook() {}
#endif

/// What one published phone state looks like, so the compatibility rail is only written when it changed.
private struct VirtualPadPublished: Equatable {
    let buttons: UInt64
    let lx: Int32, ly: Int32, rx: Int32, ry: Int32
}

/// The wireless phone gamepad backend of the shell: room settings (PIN, lock), the P1-P8 slot table, heartbeat
/// supervision and the write path into the running game framework (`dm_pad_set_player` / `dm_pad_players` via
/// ShellMain.m). Lives for the whole app so phones stay joined across the library and games.
@MainActor
@Observable
public final class VirtualPadManager {
    /// One joined phone.
    public struct Client: Identifiable, Equatable, Sendable {
        /// Player number 1...8 (engine player 0...7).
        public let slot: Int
        public var name: String
        public var latencyMs: Double?
        public var lastHeartbeat: Date
        public var state: VirtualPadState
        public var id: Int { slot }

        public init(slot: Int, name: String, latencyMs: Double? = nil, lastHeartbeat: Date, state: VirtualPadState = .neutral) {
            self.slot = slot
            self.name = name
            self.latencyMs = latencyMs
            self.lastHeartbeat = lastHeartbeat
            self.state = state
        }
    }

    public static let shared = VirtualPadManager()

    public private(set) var isRunning = false
    public private(set) var addresses: [String] = []
    public private(set) var clients: [Client] = []
    /// 4-digit room PIN, required on join while `pinEnabled` is on.
    public private(set) var pin: String = VirtualPadManager.makePIN()
    public private(set) var lastError: String?
    public private(set) var injectionState: VirtualPadInjectionState = .none
    /// Live counters and key events of the GCController compatibility proxy, refreshed every tick for the panel.
    public private(set) var diagnostics = VirtualPadDiagnostics()
    /// Bumped by the monitor so views showing elapsed times re-render.
    public private(set) var tickCount = 0
    public var pinEnabled = false
    /// When on and `pinEnabled` is on, the QR code link carries `?pin=XXXX` so a phone joins in one step.
    public var includePinInQR = true
    public var isLocked = false
    public var httpPort: UInt16 = VirtualPadProtocol.defaultHTTPPort
    public var webSocketPort: UInt16 = VirtualPadProtocol.defaultWebSocketPort
    /// Phone input turned into library actions while the library is in front: (action, device, released). The host
    /// (ShellHostModel.startControllers) appends these to `ShellInputLog`; while a game launches or runs the manager is
    /// paused through `setLibraryInputActive(false)` and nothing is emitted.
    public var onLibraryInput: ((ShellInput.Action, InputDevice, Bool) -> Void)?

    @ObservationIgnored private var server: VirtualPadServer?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var slotConnections: [Int: UInt64] = [:]
    @ObservationIgnored private var connectionSlots: [UInt64: Int] = [:]
    @ObservationIgnored private var published: [Int: VirtualPadPublished] = [:]
    /// True while the library may consume phone input (set by ShellHostModel from `!isBusyWithGame`).
    @ObservationIgnored private var libraryInputActive = false
    @ObservationIgnored private var shellInput = VirtualPadShellInput()
    @ObservationIgnored private var libraryRepeatTask: Task<Void, Never>?
    @ObservationIgnored private var libraryRepeating: (action: ShellInput.Action, slot: Int)?

    private init() {}

    // MARK: Derived state

    public var primaryAddress: String? { addresses.first }
    public var httpURL: URL? { primaryAddress.flatMap { URL(string: "http://\($0):\(httpPort)/") } }
    public var webSocketURL: URL? { primaryAddress.flatMap { URL(string: "ws://\($0):\(webSocketPort)/") } }
    public var httpURLString: String { httpURL?.absoluteString ?? "" }
    public var webSocketURLString: String { webSocketURL?.absoluteString ?? "" }
    /// The page link phones open: the HTTP address, plus `?pin=XXXX` while a PIN is required and shown in the code.
    public var qrURLString: String {
        Self.qrLink(base: httpURLString, pinEnabled: pinEnabled, includePin: includePinInQR, pin: pin)
    }
    public var qrURL: URL? { URL(string: qrURLString) }
    public var otherAddresses: [String] { Array(addresses.dropFirst()) }
    /// Slots held by joined phones, player numbers 1...8.
    public var virtualSlots: [Int] { clients.map(\.slot).sorted() }

    // MARK: Room control

    /// Starts both listeners and begins heartbeat supervision. No-op when already running.
    public func start() {
        guard !isRunning else { return }
        lastError = nil
        let server = VirtualPadServer()
        server.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
        }
        do {
            try server.start(httpPort: httpPort, webSocketPort: webSocketPort)
        } catch {
            server.onEvent = nil
            server.stop()
            lastError = error.localizedDescription
            return
        }
        self.server = server
        addresses = VirtualPadServer.lanIPv4Addresses()
        isRunning = true
        injectionState = VirtualPadInjectionState(rawValue: dm_shell_pad_state()) ?? .none
        // Publish joined phones synchronously as soon as dm_shell_vpad_activate() turns the proxy on.
        dm_shell_vpad_set_activate_hook(vpadActivateHook)
        if injectionState == .proxy { publishJoinedPhonesToProxy() }
        refreshDiagnostics()
        startMonitor()
    }

    /// Stops both listeners, drops every phone and zeroes their pads in the running game.
    public func stop() {
        monitorTask?.cancel()
        monitorTask = nil
        let joined = clients
        for client in joined {
            release(slot: client.slot)
        }
        clients.removeAll()
        slotConnections.removeAll()
        connectionSlots.removeAll()
        published.removeAll()
        stopLibraryRepeat()
        shellInput = VirtualPadShellInput()
        _ = dm_shell_pad_set_players(1)
        server?.onEvent = nil
        server?.stop()
        server = nil
        isRunning = false
        addresses = []
        lastError = nil
        injectionState = VirtualPadInjectionState(rawValue: dm_shell_pad_state()) ?? .none
        refreshDiagnostics()
    }

    /// Called synchronously at the end of dm_shell_vpad_activate() (inside dm_shell_start_game): the proxy is live and
    /// dm_shell_pad_state() already reads PROXY, so every joined phone is written into the proxy registry at once.
    /// The connect notifications posted here happen before the framework's DmGamepad installs its observers, but the
    /// proxies are in +[GCController controllers] for its first scan and the 0.5/1.5/3.0 s re-announce covers late
    /// observers (VirtualGCControllerProxy.m vg_reannounce).
    @MainActor public func proxyDidActivate() {
        guard isRunning else { return }
        injectionState = currentInjectionState
        publishJoinedPhonesToProxy()
        refreshDiagnostics()
    }

    /// Writes every joined phone into the compatibility proxy, replacing the dedup cache first so unchanged states are
    /// still re-published after a game launches (the previous game's deactivate cleared the C side).
    private func publishJoinedPhonesToProxy() {
        guard currentInjectionState == .proxy else { return }
        published.removeAll()
        let padMap = VirtualPadPadMap.current
        for client in clients {
            let values = client.state.dmValues()
            // The engine's pad_map_apply runs on the proxy rail only (DmGamepad.m pad_report); pre-invert DM_PAD_MAP so
            // the game still gets the phone's own Switch A/B/X/Y, exactly as the direct rail and the library do.
            let buttons = padMap.compensated(client.state.buttons).rawValue
            published[client.slot] = VirtualPadPublished(buttons: buttons, lx: values.lx, ly: values.ly, rx: values.rx, ry: values.ry)
            dm_shell_vpad_set(Int32(client.slot - 1), 1, buttons, values.lx, values.ly, values.rx, values.ry)
        }
    }

    // MARK: Library input (phone → ShellInput while no game runs)

    /// Enables or pauses turning phone states into `ShellInput` actions. ShellHostModel keeps this at `!isBusyWithGame`:
    /// on in the library, off while a game launches or runs. Turning it off forgets every held control, stops the
    /// repeat task and emits the releases of what was still held (the host forwards releases even while busy, like the
    /// physical adapter does).
    public func setLibraryInputActive(_ active: Bool) {
        guard libraryInputActive != active else { return }
        libraryInputActive = active
        if !active { clearLibraryInput(emitReleases: true) }
    }

    /// True while phone input is forwarded to the library.
    public var isLibraryInputActive: Bool { libraryInputActive }

    private var libraryDevice: InputDevice { .controller(.nintendo) }

    private func clearLibraryInput(emitReleases: Bool) {
        stopLibraryRepeat()
        let released = shellInput.resetAll()
        if emitReleases {
            for action in released { onLibraryInput?(action, libraryDevice, true) }
        }
    }

    /// Feeds one phone state into the library mapper: rising-edge presses and releases of buttons and directions, and
    /// held directions (D-pad, left stick, L/R) auto-repeat after `RepeatTiming.delay` every `RepeatTiming.interval`.
    /// Only while the library is in front: no game is running (`dm_shell_pad_state() == .none`) and the host allows it.
    private func feedLibraryInput(slot: Int, state: VirtualPadState) {
        guard libraryInputActive, currentInjectionState == .none else { return }
        let (pressed, released) = shellInput.changes(slot: slot, state: state)
        for action in released {
            if libraryRepeating?.slot == slot, libraryRepeating?.action == action { stopLibraryRepeat() }
            onLibraryInput?(action, libraryDevice, true)
        }
        for action in pressed {
            onLibraryInput?(action, libraryDevice, false)
            if VirtualPadShellInput.isDirection(action) { startLibraryRepeat(action, slot: slot) }
        }
    }

    private func startLibraryRepeat(_ action: ShellInput.Action, slot: Int) {
        stopLibraryRepeat()
        libraryRepeating = (action: action, slot: slot)
        libraryRepeatTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(RepeatTiming.delay))
            while !Task.isCancelled {
                guard self.libraryInputActive, self.currentInjectionState == .none else { return }
                self.onLibraryInput?(action, .controller(.nintendo), false)
                try? await Task.sleep(for: .seconds(RepeatTiming.interval))
            }
        }
    }

    private func stopLibraryRepeat() {
        libraryRepeatTask?.cancel()
        libraryRepeatTask = nil
        libraryRepeating = nil
    }

    private func forgetLibrarySlot(_ slot: Int) {
        if libraryRepeating?.slot == slot { stopLibraryRepeat() }
        let released = shellInput.reset(slot: slot)
        guard libraryInputActive else { return }
        for action in released { onLibraryInput?(action, libraryDevice, true) }
    }

    /// Regenerates the 4-digit PIN. Phones already in the room stay; new joins need the new PIN.
    public func refreshPin() {
        pin = Self.makePIN()
    }

    /// Removes a phone, tells it why and frees its slot after zeroing its pad.
    public func kick(slot: Int) {
        if let connection = slotConnections[slot] {
            server?.send(VirtualPadServerMessage.kicked(reason: "kicked").jsonString(), to: connection)
            server?.close(connection)
        }
        removeClient(slot: slot)
    }

    // MARK: Server events

    private func handle(_ event: VirtualPadServerEvent) {
        switch event {
        case .message(let connection, let data):
            guard let message = VirtualPadClientMessage.parse(data) else { return }
            handle(message, from: connection)
        case .closed(let connection):
            dropConnection(connection)
        case .failed(let reason):
            guard isRunning else { return }
            lastError = reason
            stop()
        }
    }

    private func handle(_ message: VirtualPadClientMessage, from connection: UInt64) {
        switch message {
        case .join(let pin, let name):
            if connectionSlots[connection] == nil {
                join(connection: connection, pin: pin, name: name)
            }
        case .state(let state, let rttMs):
            guard let slot = connectionSlots[connection], let index = clients.firstIndex(where: { $0.slot == slot }) else { return }
            let now = Date()
            clients[index].state = state
            clients[index].lastHeartbeat = now
            if let rttMs { clients[index].latencyMs = Self.smoothed(clients[index].latencyMs, rttMs) }
            push(slot: slot, state: state)
            feedLibraryInput(slot: slot, state: state)
        case .ping(let id, let rttMs):
            guard let slot = connectionSlots[connection], let index = clients.firstIndex(where: { $0.slot == slot }) else {
                server?.send(VirtualPadServerMessage.pong(id: id, slot: nil).jsonString(), to: connection)
                return
            }
            clients[index].lastHeartbeat = Date()
            if let rttMs { clients[index].latencyMs = Self.smoothed(clients[index].latencyMs, rttMs) }
            server?.send(VirtualPadServerMessage.pong(id: id, slot: slot).jsonString(), to: connection)
        case .leave:
            dropConnection(connection)
            server?.close(connection)
        case .unknown:
            break
        }
    }

    private func join(connection: UInt64, pin: String?, name: String?) {
        guard let server else { return }
        if isLocked {
            server.send(VirtualPadServerMessage.error(code: "locked", message: "The room is locked.").jsonString(), to: connection)
            return
        }
        if pinEnabled && (pin ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != self.pin {
            server.send(VirtualPadServerMessage.error(code: "bad_pin", message: "Wrong PIN.").jsonString(), to: connection)
            return
        }
        guard let slot = Self.allocateSlot(takenVirtual: Set(clients.map(\.slot)), physicalSlots: Self.physicalOccupiedSlots()) else {
            server.send(VirtualPadServerMessage.error(code: "full", message: "All eight player slots are in use.").jsonString(), to: connection)
            return
        }
        let client = Client(slot: slot, name: Self.sanitized(name: name), latencyMs: nil, lastHeartbeat: Date())
        clients.append(client)
        clients.sort { $0.slot < $1.slot }
        slotConnections[slot] = connection
        connectionSlots[connection] = slot
        server.send(VirtualPadServerMessage.welcome(slot: slot, name: client.name, pinRequired: pinEnabled, locked: isLocked).jsonString(), to: connection)
        pushMask()
        // Join while a game runs (proxy or direct rail): connect the slot right away instead of waiting for the next tick.
        push(slot: slot, state: client.state)
    }

    private func dropConnection(_ connection: UInt64) {
        guard let slot = connectionSlots[connection] else { return }
        removeClient(slot: slot)
    }

    private func removeClient(slot: Int) {
        if let connection = slotConnections.removeValue(forKey: slot) {
            connectionSlots.removeValue(forKey: connection)
        }
        clients.removeAll { $0.slot == slot }
        forgetLibrarySlot(slot)
        release(slot: slot)
        pushMask()
    }

    // MARK: Monitor (heartbeat timeout, keepalive, injection state)

    private func startMonitor() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(VirtualPadProtocol.heartbeatCheckInterval))
                guard let self else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        guard isRunning else { return }
        tickCount &+= 1
        let now = Date()
        let expired = clients.filter { now.timeIntervalSince($0.lastHeartbeat) > VirtualPadProtocol.heartbeatTimeout }
        for client in expired {
            if let connection = slotConnections[client.slot] {
                server?.send(VirtualPadServerMessage.kicked(reason: "timeout").jsonString(), to: connection)
                server?.close(connection)
            }
            removeClient(slot: client.slot)
        }
        let state = currentInjectionState
        if state != injectionState {
            injectionState = state
            published.removeAll()
        }
        refreshDiagnostics()
        guard !clients.isEmpty else { return }
        switch state {
        case .ready:
            // DmGamepad.m calls dm_pad_players(pad_slot_mask(&g_slots)) on every physical controller change, and
            // dm_pad_players replaces the whole mask (hle_hid.c: g_players = mask | 1 | g_script_players). Re-assert the
            // merged mask and rewrite every virtual pad's held state so a physical connect/disconnect never drops a phone.
            pushMask()
            for client in clients { push(slot: client.slot, state: client.state, assertMask: false) }
        case .proxy:
            // A game launched after phones joined: publish each slot once; later changes go out from handle(_:from:).
            for client in clients { push(slot: client.slot, state: client.state) }
        case .none, .unsupported:
            break
        }
    }

    private var currentInjectionState: VirtualPadInjectionState {
        VirtualPadInjectionState(rawValue: dm_shell_pad_state()) ?? .none
    }

    /// Reads the compatibility proxy's counters and event ring (VirtualGCControllerProxy.m) into `diagnostics`.
    private func refreshDiagnostics() {
        var active: Int32 = 0, allocated: Int32 = 0, handlers: Int32 = 0
        var queries: UInt64 = 0, calls: UInt64 = 0
        dm_shell_vpad_diag(&active, &allocated, &queries, &handlers, &calls)
        var text = ""
        var length = dm_shell_vpad_events(nil, 0)
        if length > 0 {
            var buffer = [CChar](repeating: 0, count: Int(length) + 1)
            length = dm_shell_vpad_events(&buffer, Int32(buffer.count))
            text = String(cString: buffer)
        }
        let next = VirtualPadDiagnostics(activeProxies: Int(active), allocatedProxies: Int(allocated),
                                         controllerQueries: queries, handlersAttached: Int(handlers),
                                         handlerCalls: calls, events: VirtualPadDiagnostics.eventLines(from: text))
        if next != diagnostics { diagnostics = next }
    }

    // MARK: Injection

    private func pushMask() {
        guard currentInjectionState == .ready else { return }
        _ = dm_shell_pad_set_players(mergedMask())
    }

    /// Writes one phone slot on whichever rail the running game uses: direct hooks (dm_pad_set_player /
    /// dm_pad_players) when the framework exports them, else the GCController compatibility proxy. Phones can join,
    /// move and leave while in the library, so `.none` simply drops the write; `.proxy` / `.ready` publish on the next
    /// tick or immediately.
    private func push(slot: Int, state: VirtualPadState, assertMask: Bool = true) {
        let mode = currentInjectionState
        let values = state.dmValues()
        switch mode {
        case .ready:
            if assertMask { _ = dm_shell_pad_set_players(mergedMask()) }
            _ = dm_shell_pad_set_player(Int32(slot - 1), values.buttons, values.lx, values.ly, values.rx, values.ry)
        case .proxy:
            // Pre-invert the engine's DM_PAD_MAP (DmGamepad.m pad_report applies it to every GCController, the proxy
            // included) so the phone's Switch A/B/X/Y reach the game unchanged, like on the direct rail and in the library.
            let buttons = VirtualPadPadMap.current.compensated(state.buttons).rawValue
            let published = VirtualPadPublished(buttons: buttons, lx: values.lx, ly: values.ly, rx: values.rx, ry: values.ry)
            guard self.published[slot] != published else { return }
            self.published[slot] = published
            dm_shell_vpad_set(Int32(slot - 1), 1, buttons, values.lx, values.ly, values.rx, values.ry)
        case .none, .unsupported:
            break
        }
    }

    /// Zeroes and frees one slot on both rails (the inactive one is a no-op). The proxy is only told when the slot was
    /// actually published, so freeing a slot in the library never allocates a dormant virtual controller.
    private func release(slot: Int) {
        let wasPublished = published.removeValue(forKey: slot) != nil
        let inProxy = currentInjectionState == .proxy
        _ = dm_shell_pad_set_player(Int32(slot - 1), 0, 0, 0, 0, 0)
        if wasPublished || inProxy { dm_shell_vpad_set(Int32(slot - 1), 0, 0, 0, 0, 0, 0) }
    }

    /// The player mask handed to `dm_pad_players`: player 1, the joined phones and the physical controllers' slots.
    public func mergedMask() -> UInt32 {
        Self.mergedMask(virtualSlots: virtualSlots, physicalCount: Self.physicalControllerCount())
    }

    // MARK: Pure rules (tested without Network or GameController)

    /// Picks the first free player slot from P1 up to P8 that neither a joined phone nor a physical controller holds.
    /// Phones fill P1, P2, ... in order so a single phone is player 1 (P1 → P8); slots 0..<count are skipped because
    /// pad_slots.h hands physical controllers the lowest free slot first (0 = P1).
    public nonisolated static func allocateSlot(takenVirtual: Set<Int>, physicalSlots: Set<Int>) -> Int? {
        for index in 0..<VirtualPadProtocol.maxSlots {
            let slot = index + 1
            if takenVirtual.contains(slot) || physicalSlots.contains(index) { continue }
            return slot
        }
        return nil
    }

    /// Bit p: player p + 1 has a controller. Player 1 always counts (hle_hid.c). Physical controllers take slots
    /// 0..<physicalCount (pad_slots.h: lowest free slot first).
    public nonisolated static func mergedMask(virtualSlots: [Int], physicalCount: Int) -> UInt32 {
        var mask: UInt32 = 1
        for slot in virtualSlots where (1...VirtualPadProtocol.maxSlots).contains(slot) {
            mask |= UInt32(1) << UInt32(slot - 1)
        }
        let count = min(max(physicalCount, 0), VirtualPadProtocol.maxSlots)
        if count > 0 { mask |= (UInt32(1) << UInt32(count)) - 1 }
        return mask & 0xFF
    }

    /// Trimmed, control characters dropped, capped at `nameMaxLength`; "Phone" when nothing is left.
    public nonisolated static func sanitized(name: String?) -> String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = String(trimmed.filter { !$0.isNewline && !$0.isControlCharacter })
        let capped = String(cleaned.prefix(VirtualPadProtocol.nameMaxLength)).trimmingCharacters(in: .whitespaces)
        return capped.isEmpty ? "Phone" : capped
    }

    public nonisolated static func makePIN() -> String {
        String(format: "%04d", Int.random(in: 0...9999))
    }

    /// The link the QR code encodes: the page address plus `?pin=XXXX` only while a PIN is required and the
    /// "Include PIN in QR code" switch is on. The H5 page reads `pin` from the query and joins in one step.
    public nonisolated static func qrLink(base: String, pinEnabled: Bool, includePin: Bool, pin: String) -> String {
        guard !base.isEmpty, pinEnabled, includePin, !pin.isEmpty else { return base }
        return base + (base.contains("?") ? "&" : "?") + "pin=" + pin
    }

    /// Exponential moving average so the latency readout does not jump with every ping.
    public nonisolated static func smoothed(_ previous: Double?, _ sample: Double) -> Double {
        guard let previous else { return sample }
        return previous * 0.7 + sample * 0.3
    }

    /// Connected physical controllers as GameController lists them (the same pads DmGamepad.m listens to), leaving
    /// out the compatibility proxy's virtual GCControllers so phones never count as physical pads.
    public nonisolated static func physicalControllerCount() -> Int {
        var count = 0
        for pad in GCController.controllers() where !isVirtualController(pad) && (pad.extendedGamepad != nil || pad.microGamepad != nil) {
            count += 1
        }
        return min(count, VirtualPadProtocol.maxSlots)
    }

    /// Selector the compatibility proxy's VGVirtualController answers (`VirtualGCControllerProxy.m`).
    public nonisolated static let virtualProxyMarker = "dm_virtualPadProxy"

    /// True for the virtual GCControllers of VirtualGCControllerProxy.m (they answer the `dm_virtualPadProxy` marker
    /// selector). The shell's GamepadAdapter uses the same test so phones are only listed by this manager.
    public nonisolated static func isVirtualController(_ pad: GCController) -> Bool {
        isVirtualObject(pad)
    }

    /// The marker test itself, on any NSObject (GCController included), so the rule is testable without hardware.
    public nonisolated static func isVirtualObject(_ object: NSObject) -> Bool {
        object.responds(to: NSSelectorFromString(virtualProxyMarker))
    }

    /// Slots 0..<count, the lowest slots pad_slots hands to physical controllers.
    public nonisolated static func physicalOccupiedSlots() -> Set<Int> {
        Set(0..<physicalControllerCount())
    }
}

private extension Character {
    var isControlCharacter: Bool {
        guard let scalar = unicodeScalars.first, unicodeScalars.count == 1 else { return false }
        return scalar.value < 0x20 || scalar.value == 0x7F
    }
}
