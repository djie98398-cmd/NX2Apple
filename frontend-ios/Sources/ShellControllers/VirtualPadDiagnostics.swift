import Foundation

/// Live counters of the GCController compatibility proxy (`VirtualGCControllerProxy.m`: `dm_shell_vpad_diag` and
/// `dm_shell_vpad_events`), refreshed every heartbeat tick and shown at the bottom of `VirtualPadPanelView` for
/// on-device diagnosis: is the proxy active, is the game querying `+[GCController controllers]`, did it attach a
/// `valueChangedHandler`, and which key events happened recently.
public struct VirtualPadDiagnostics: Equatable, Sendable {
    /// Connected proxies the running game can see.
    public var activeProxies: Int
    /// Proxy objects created so far (slots 0..7, reused across games).
    public var allocatedProxies: Int
    /// `+[GCController controllers]` calls answered by the proxy while it is active.
    public var controllerQueries: UInt64
    /// Connected proxies whose `valueChangedHandler` is currently set by the game.
    public var handlersAttached: Int
    /// Times a non-nil `valueChangedHandler` was invoked by a phone state change.
    public var handlerCalls: UInt64
    /// The newest `eventLimit` key events ("  12.34s handler_set P1"), oldest first.
    public var events: [String]

    public static let eventLimit = 10

    public init(activeProxies: Int = 0, allocatedProxies: Int = 0, controllerQueries: UInt64 = 0,
                handlersAttached: Int = 0, handlerCalls: UInt64 = 0, events: [String] = []) {
        self.activeProxies = activeProxies
        self.allocatedProxies = allocatedProxies
        self.controllerQueries = controllerQueries
        self.handlersAttached = handlersAttached
        self.handlerCalls = handlerCalls
        self.events = events.count > Self.eventLimit ? Array(events.suffix(Self.eventLimit)) : events
    }

    /// Splits the newline-separated ring buffer of `dm_shell_vpad_events` into its last `limit` non-empty lines.
    public nonisolated static func eventLines(from text: String, limit: Int = eventLimit) -> [String] {
        let lines = text.split(whereSeparator: { $0.isNewline })
            .map { String($0) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard limit > 0 else { return [] }
        return Array(lines.suffix(limit))
    }

    /// Short name of an injection state for the diagnostics readout and the copied log.
    public nonisolated static func modeName(_ state: VirtualPadInjectionState) -> String {
        switch state {
        case .none: return "waiting"
        case .ready: return "direct"
        case .proxy: return "compatibility proxy"
        case .unsupported: return "unavailable"
        }
    }

    /// The plain-text log the panel's "Copy diagnostics log" button puts on the pasteboard.
    public nonisolated static func report(diagnostics: VirtualPadDiagnostics, injectionState: VirtualPadInjectionState) -> String {
        var lines: [String] = []
        lines.append("NX2Apple phone gamepad diagnostics")
        lines.append("Injection: \(modeName(injectionState)) (\(injectionState.rawValue))")
        lines.append("Active proxies: \(diagnostics.activeProxies) (allocated \(diagnostics.allocatedProxies))")
        lines.append("controllers queries: \(diagnostics.controllerQueries)")
        lines.append("Handlers attached: \(diagnostics.handlersAttached)")
        lines.append("valueChangedHandler calls: \(diagnostics.handlerCalls)")
        lines.append("Events (\(diagnostics.events.count)/\(eventLimit)):")
        if diagnostics.events.isEmpty {
            lines.append("  (none)")
        } else {
            lines.append(contentsOf: diagnostics.events.map { "  " + $0 })
        }
        return lines.joined(separator: "\n")
    }
}
