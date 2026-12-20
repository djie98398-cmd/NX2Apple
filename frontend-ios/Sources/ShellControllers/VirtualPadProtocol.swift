import CoreFoundation
import Foundation

/// The 16 buttons a phone can drive, with the engine's `DM_BTN_*` bit layout (engine/dm/host/dm_input.h) so the
/// value can be handed to `dm_pad_set_player` unchanged.
public struct VirtualPadButtons: OptionSet, Sendable, Hashable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let a = VirtualPadButtons(rawValue: 1 << 0)
    public static let b = VirtualPadButtons(rawValue: 1 << 1)
    public static let x = VirtualPadButtons(rawValue: 1 << 2)
    public static let y = VirtualPadButtons(rawValue: 1 << 3)
    public static let leftStick = VirtualPadButtons(rawValue: 1 << 4)
    public static let rightStick = VirtualPadButtons(rawValue: 1 << 5)
    public static let l = VirtualPadButtons(rawValue: 1 << 6)
    public static let r = VirtualPadButtons(rawValue: 1 << 7)
    public static let zl = VirtualPadButtons(rawValue: 1 << 8)
    public static let zr = VirtualPadButtons(rawValue: 1 << 9)
    public static let plus = VirtualPadButtons(rawValue: 1 << 10)
    public static let minus = VirtualPadButtons(rawValue: 1 << 11)
    public static let left = VirtualPadButtons(rawValue: 1 << 12)
    public static let up = VirtualPadButtons(rawValue: 1 << 13)
    public static let right = VirtualPadButtons(rawValue: 1 << 14)
    public static let down = VirtualPadButtons(rawValue: 1 << 15)

    /// Only the bits that reach the game's `NpadButton` mask.
    public static let gameMask: UInt64 = 0xFFFF

    public static let namedButtons: [VirtualPadNamedButton] = [
        VirtualPadNamedButton(name: "A", button: .a), VirtualPadNamedButton(name: "B", button: .b),
        VirtualPadNamedButton(name: "X", button: .x), VirtualPadNamedButton(name: "Y", button: .y),
        VirtualPadNamedButton(name: "LS", button: .leftStick), VirtualPadNamedButton(name: "RS", button: .rightStick),
        VirtualPadNamedButton(name: "L", button: .l), VirtualPadNamedButton(name: "R", button: .r),
        VirtualPadNamedButton(name: "ZL", button: .zl), VirtualPadNamedButton(name: "ZR", button: .zr),
        VirtualPadNamedButton(name: "Plus", button: .plus), VirtualPadNamedButton(name: "Minus", button: .minus),
        VirtualPadNamedButton(name: "Left", button: .left), VirtualPadNamedButton(name: "Up", button: .up),
        VirtualPadNamedButton(name: "Right", button: .right), VirtualPadNamedButton(name: "Down", button: .down),
    ]

    /// Looks a button up by its `DM_KEYS` name ("A", "ZL", "Up", ...), ignoring case.
    public static func named(_ name: String) -> VirtualPadButtons? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return namedButtons.first { $0.name.lowercased() == key }?.button
    }
}

public struct VirtualPadNamedButton: Sendable, Identifiable, Equatable {
    public let name: String
    public let button: VirtualPadButtons
    public var id: String { name }
    public init(name: String, button: VirtualPadButtons) {
        self.name = name
        self.button = button
    }
}

/// One phone's controller state: the button mask and four axes normalized to -1.0...1.0 (`+Y` is up, the host's
/// convention: engine/dm/host/dm_input.h "sticks ±32767", DmGamepad.m "host: up is positive").
public struct VirtualPadState: Sendable, Equatable {
    public var buttons: VirtualPadButtons
    public var lx: Float
    public var ly: Float
    public var rx: Float
    public var ry: Float

    public init(buttons: VirtualPadButtons = [], lx: Float = 0, ly: Float = 0, rx: Float = 0, ry: Float = 0) {
        self.buttons = buttons
        self.lx = lx
        self.ly = ly
        self.rx = rx
        self.ry = ry
    }

    public static let neutral = VirtualPadState()

    public var isNeutral: Bool {
        buttons.isEmpty && lx == 0 && ly == 0 && rx == 0 && ry == 0
    }

    public func clamped() -> VirtualPadState {
        VirtualPadState(buttons: VirtualPadButtons(rawValue: buttons.rawValue & VirtualPadButtons.gameMask),
                        lx: Self.clamp(lx), ly: Self.clamp(ly), rx: Self.clamp(rx), ry: Self.clamp(ry))
    }

    /// The exact values `dm_pad_set_player` takes: the 16 button bits and each axis scaled to `-32767...32767`.
    public func dmValues() -> (buttons: UInt64, lx: Int32, ly: Int32, rx: Int32, ry: Int32) {
        let clean = clamped()
        return (clean.buttons.rawValue,
                Self.scale(clean.lx), Self.scale(clean.ly), Self.scale(clean.rx), Self.scale(clean.ry))
    }

    public static func clamp(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return max(-1, min(1, value))
    }

    public static func scale(_ value: Float) -> Int32 {
        Int32((clamp(value) * 32767).rounded())
    }
}

/// Wire protocol shared by the iPad shell and the phone's H5 page (built in the next step).
///
/// Phone → iPad (JSON text frames):
///   {"type":"join","pin":"1234","name":"Alan"}        join the room; pin and name are optional
///   {"type":"state","buttons":<int|string>,"lx":0,"ly":0,"rx":0,"ry":0,"rtt":12}
///                                                     buttons: integer, decimal/0x-hex string, "A+B" or ["A","B"];
///                                                     axes in -1.0...1.0 (+Y up); rtt optional for the latency readout
///   {"type":"ping","id":7,"rtt":12}                   heartbeat; `id` is echoed in `pong`
///   {"type":"leave"}                                  leave without being kicked
/// iPad → phone:
///   {"type":"welcome","slot":1,...}                   slot 1...8 assigned
///   {"type":"pong","id":7,"slot":1}
///   {"type":"kicked","reason":"timeout"}              removed (timeout, kick, room stopped)
///   {"type":"error","code":"bad_pin|locked|full","message":"..."}
public enum VirtualPadProtocol {
    public static let version = 1
    public static let defaultHTTPPort: UInt16 = 8765
    public static let defaultWebSocketPort: UInt16 = 8766
    /// Player slots No1..No8 (engine/dm/host/dm_input.h `DM_PLAYERS 8`).
    public static let maxSlots = 8
    /// A phone that sends nothing (state or ping) for this long is dropped and its slot is zeroed and freed.
    public static let heartbeatTimeout: TimeInterval = 2.5
    public static let heartbeatCheckInterval: TimeInterval = 0.4
    public static let nameMaxLength = 24
}

/// The `id` of a `ping`, echoed unchanged in its `pong`.
public enum VirtualPadClientID: Sendable, Equatable {
    case number(Double)
    case text(String)

    public var jsonValue: Any {
        switch self {
        case .number(let value): return NSNumber(value: value)
        case .text(let value): return value
        }
    }
}

public enum VirtualPadClientMessage: Sendable, Equatable {
    case join(pin: String?, name: String?)
    case state(VirtualPadState, rttMs: Double?)
    case ping(id: VirtualPadClientID?, rttMs: Double?)
    case leave
    case unknown(type: String)

    /// Parses one text frame. Nil when the text is not a JSON object.
    public static func parse(_ data: Data) -> VirtualPadClientMessage? {
        parse(text: String(decoding: data, as: UTF8.self))
    }

    public static func parse(text: String) -> VirtualPadClientMessage? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let type = (object["type"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch type {
        case "join":
            return .join(pin: stringValue(object["pin"]), name: stringValue(object["name"]))
        case "state":
            let buttons = VirtualPadButtons.parse(object["buttons"]) ?? []
            let state = VirtualPadState(buttons: buttons,
                                        lx: floatValue(object["lx"]) ?? 0,
                                        ly: floatValue(object["ly"]) ?? 0,
                                        rx: floatValue(object["rx"]) ?? 0,
                                        ry: floatValue(object["ry"]) ?? 0).clamped()
            return .state(state, rttMs: nonNegative(object["rtt"]))
        case "ping":
            return .ping(id: clientID(object["id"] ?? object["t"]), rttMs: nonNegative(object["rtt"]))
        case "leave":
            return .leave
        default:
            return .unknown(type: type)
        }
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let text = value as? String { return text }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
        return nil
    }

    private static func floatValue(_ value: Any?) -> Float? {
        guard let value else { return nil }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return Float(truncating: number)
        }
        if let text = value as? String { return Float(text) }
        return nil
    }

    private static func nonNegative(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            if let text = value as? String, let parsed = Double(text) { return max(0, parsed) }
            return nil
        }
        let parsed = number.doubleValue
        return parsed.isFinite ? max(0, parsed) : nil
    }

    private static func clientID(_ value: Any?) -> VirtualPadClientID? {
        guard let value else { return nil }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return .number(number.doubleValue)
        }
        if let text = value as? String { return .text(text) }
        return nil
    }
}

public enum VirtualPadServerMessage: Sendable, Equatable {
    case welcome(slot: Int, name: String, pinRequired: Bool, locked: Bool)
    case pong(id: VirtualPadClientID?, slot: Int?)
    case kicked(reason: String)
    case error(code: String, message: String)

    public func jsonString() -> String {
        var payload: [String: Any] = [:]
        switch self {
        case .welcome(let slot, let name, let pinRequired, let locked):
            payload = [
                "type": "welcome",
                "protocol": "nx2apple-virtual-pad",
                "version": VirtualPadProtocol.version,
                "slot": slot,
                "name": name,
                "pinRequired": pinRequired,
                "locked": locked,
                "heartbeatTimeoutMs": Int(VirtualPadProtocol.heartbeatTimeout * 1000),
                "buttons": Self.buttonTable,
                "axes": "lx,ly,rx,ry: -1.0...1.0, +Y is up",
            ]
        case .pong(let id, let slot):
            payload = ["type": "pong"]
            if let id { payload["id"] = id.jsonValue }
            if let slot { payload["slot"] = slot }
        case .kicked(let reason):
            payload = ["type": "kicked", "reason": reason]
        case .error(let code, let message):
            payload = ["type": "error", "code": code, "message": message]
        }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    private static let buttonTable: [String: UInt64] = Dictionary(
        uniqueKeysWithValues: VirtualPadButtons.namedButtons.map { ($0.name, $0.button.rawValue) }
    )
}

extension VirtualPadButtons {
    /// Accepts an integer mask, a decimal or 0x-hex string, "A+B" / "A,B" or an array of names or numbers.
    public static func parse(_ value: Any?) -> VirtualPadButtons? {
        guard let value else { return nil }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            return VirtualPadButtons(rawValue: number.uint64Value & gameMask)
        }
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed.isEmpty { return [] }
            if trimmed.hasPrefix("0x") {
                guard let raw = UInt64(trimmed.dropFirst(2), radix: 16) else { return nil }
                return VirtualPadButtons(rawValue: raw & gameMask)
            }
            if let raw = UInt64(trimmed) { return VirtualPadButtons(rawValue: raw & gameMask) }
            var out: VirtualPadButtons = []
            var matched = false
            for part in trimmed.split(whereSeparator: { "+|,; ".contains($0) }) {
                if let button = VirtualPadButtons.named(String(part)) {
                    out.insert(button)
                    matched = true
                }
            }
            return matched ? out : nil
        }
        if let array = value as? [Any] {
            var out: VirtualPadButtons = []
            var matched = false
            for item in array {
                if let name = item as? String, let button = VirtualPadButtons.named(name) {
                    out.insert(button)
                    matched = true
                } else if let number = item as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                    out.insert(VirtualPadButtons(rawValue: number.uint64Value & gameMask))
                    matched = true
                }
            }
            return matched ? out : nil
        }
        return nil
    }
}
