import Foundation
import GameController
import Observation

/// State of the running game framework's pad hooks, as ShellMain.m reports it (`dm_shell_pad_state`).
public enum VirtualPadInjectionState: Int32, Sendable {
    case none = 0
    case ready = 1
    case unsupported = 2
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
#else
private func dm_shell_pad_state() -> Int32 { VirtualPadInjectionState.none.rawValue }
private func dm_shell_pad_set_player(_ slot: Int32, _ buttons: UInt64, _ lx: Int32, _ ly: Int32, _ rx: Int32, _ ry: Int32) -> Bool { false }
private func dm_shell_pad_set_players(_ mask: UInt32) -> Bool { false }
#endif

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
    /// Bumped by the monitor so views showing elapsed times re-render.
    public private(set) var tickCount = 0
    public var pinEnabled = false
    public var isLocked = false
    public var httpPort: UInt16 = VirtualPadProtocol.defaultHTTPPort
    public var webSocketPort: UInt16 = VirtualPadProtocol.defaultWebSocketPort

    @ObservationIgnored private var server: VirtualPadServer?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var slotConnections: [Int: UInt64] = [:]
    @ObservationIgnored private var connectionSlots: [UInt64: Int] = [:]

    private init() {}

    // MARK: Derived state

    public var primaryAddress: String? { addresses.first }
    public var httpURL: URL? { primaryAddress.flatMap { URL(string: "http://\($0):\(httpPort)/") } }
    public var webSocketURL: URL? { primaryAddress.flatMap { URL(string: "ws://\($0):\(webSocketPort)/") } }
    public var httpURLString: String { httpURL?.absoluteString ?? "" }
    public var webSocketURLString: String { webSocketURL?.absoluteString ?? "" }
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
        startMonitor()
    }

    /// Stops both listeners, drops every phone and zeroes their pads in the running game.
    public func stop() {
        monitorTask?.cancel()
        monitorTask = nil
        let joined = clients
        for client in joined {
            _ = dm_shell_pad_set_player(Int32(client.slot - 1), 0, 0, 0, 0, 0)
        }
        clients.removeAll()
        slotConnections.removeAll()
        connectionSlots.removeAll()
        _ = dm_shell_pad_set_players(1)
        server?.onEvent = nil
        server?.stop()
        server = nil
        isRunning = false
        addresses = []
        lastError = nil
        injectionState = VirtualPadInjectionState(rawValue: dm_shell_pad_state()) ?? .none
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
        _ = dm_shell_pad_set_player(Int32(slot - 1), 0, 0, 0, 0, 0)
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
        let state = VirtualPadInjectionState(rawValue: dm_shell_pad_state()) ?? .none
        if state != injectionState { injectionState = state }
        guard state == .ready, !clients.isEmpty else { return }
        // DmGamepad.m calls dm_pad_players(pad_slot_mask(&g_slots)) on every physical controller change, and
        // dm_pad_players replaces the whole mask (hle_hid.c: g_players = mask | 1 | g_script_players). Re-assert the
        // merged mask and rewrite every virtual pad's held state so a physical connect/disconnect never drops a phone.
        pushMask()
        for client in clients { push(slot: client.slot, state: client.state, assertMask: false) }
    }

    // MARK: Injection

    private func pushMask() {
        guard dm_shell_pad_state() == VirtualPadInjectionState.ready.rawValue else { return }
        _ = dm_shell_pad_set_players(mergedMask())
    }

    private func push(slot: Int, state: VirtualPadState, assertMask: Bool = true) {
        guard dm_shell_pad_state() == VirtualPadInjectionState.ready.rawValue else { return }
        if assertMask { _ = dm_shell_pad_set_players(mergedMask()) }
        let values = state.dmValues()
        _ = dm_shell_pad_set_player(Int32(slot - 1), values.buttons, values.lx, values.ly, values.rx, values.ry)
    }

    /// The player mask handed to `dm_pad_players`: player 1, the joined phones and the physical controllers' slots.
    public func mergedMask() -> UInt32 {
        Self.mergedMask(virtualSlots: virtualSlots, physicalCount: Self.physicalControllerCount())
    }

    // MARK: Pure rules (tested without Network or GameController)

    /// Picks the highest free player slot (P8 down to P1) that neither a joined phone nor a physical controller holds.
    /// DmGamepad's pad_slots gives physical controllers the lowest free slot first, so the two ends do not collide.
    public nonisolated static func allocateSlot(takenVirtual: Set<Int>, physicalSlots: Set<Int>) -> Int? {
        for index in stride(from: VirtualPadProtocol.maxSlots - 1, through: 0, by: -1) {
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

    /// Exponential moving average so the latency readout does not jump with every ping.
    public nonisolated static func smoothed(_ previous: Double?, _ sample: Double) -> Double {
        guard let previous else { return sample }
        return previous * 0.7 + sample * 0.3
    }

    /// Connected physical controllers as GameController lists them (the same pads DmGamepad.m listens to).
    public nonisolated static func physicalControllerCount() -> Int {
        var count = 0
        for pad in GCController.controllers() where pad.extendedGamepad != nil || pad.microGamepad != nil {
            count += 1
        }
        return min(count, VirtualPadProtocol.maxSlots)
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
