import ShellUI

/// Turns one phone's pad state into the shell's library actions while no game is running: the same actions a real
/// controller sends through `GamepadAdapter`, so a phone can move around the library, confirm, go back, open a game's
/// settings, open Controllers and the shell's settings, and switch pages with L/R. Inputs become events on the rising
/// edge only (a held button fires once); the manager repeats held directions. The pure part of the phone → library
/// path, tested without Network or GameController.
public struct VirtualPadShellInput: Sendable {
    /// How far the left stick must move before it counts as a direction (the same threshold as `PadMapper`).
    public static let deadzone: Float = PadMapper.deadzone

    /// Phone buttons that act as shell buttons (L/R are handled as directions in `currentActions`).
    public static let buttonActions: [(button: VirtualPadButtons, action: ShellInput.Action)] = [
        (.a, .activate),
        (.b, .back),
        (.x, .settings),
        (.y, .controllers),
        (.plus, .settings),
        (.minus, .shellSettings),
    ]

    /// Actions currently held by each player slot, keyed by the control holding them ("dir", "btn.<raw>", "l", "r").
    private var held: [Int: [String: ShellInput.Action]] = [:]

    public init() {}

    /// The action of one phone button in the shell's menus: A confirms, B goes back, X and Plus (Start) open the game's
    /// settings, Y opens Controllers, Minus (Select) opens the shell's settings. L/R switch pages through
    /// `currentActions`, as left/right directions.
    public static func action(for button: VirtualPadButtons) -> ShellInput.Action? {
        for entry in buttonActions where entry.button == button { return entry.action }
        return nil
    }

    /// Every action one phone state holds right now, keyed by the control: the D-pad or the left stick past the
    /// deadzone as one direction (the stronger axis wins, D-pad over stick on the same axis), the face/menu buttons
    /// held, and L/R as left/right.
    public static func currentActions(for state: VirtualPadState) -> [String: ShellInput.Action] {
        var now: [String: ShellInput.Action] = [:]
        let dx: Float = (state.buttons.contains(.right) ? 1 : 0) - (state.buttons.contains(.left) ? 1 : 0)
        let dy: Float = (state.buttons.contains(.up) ? 1 : 0) - (state.buttons.contains(.down) ? 1 : 0)
        let x = dx != 0 ? dx : state.lx
        let y = dy != 0 ? dy : state.ly
        if let direction = PadMapper.direction(x: x, y: y) { now["dir"] = direction }
        for entry in buttonActions where state.buttons.contains(entry.button) {
            now["btn.\(entry.button.rawValue)"] = entry.action
        }
        if state.buttons.contains(.l) { now["l"] = .left }
        if state.buttons.contains(.r) { now["r"] = .right }
        return now
    }

    /// What changed for `slot`: the actions of the controls newly pressed and of those let go, each once.
    public mutating func changes(slot: Int, state: VirtualPadState) -> (pressed: [ShellInput.Action], released: [ShellInput.Action]) {
        let now = Self.currentActions(for: state)
        let before = held[slot] ?? [:]
        let pressed = Self.unique(now.filter { before[$0.key] == nil }.sorted { $0.key < $1.key }.map(\.value))
        let released = Self.unique(before.filter { now[$0.key] == nil }.sorted { $0.key < $1.key }.map(\.value))
        held[slot] = now
        return (pressed, released)
    }

    /// Forgets one phone (it left, timed out or was kicked) and returns the actions it still held, so the library
    /// receives their releases.
    public mutating func reset(slot: Int) -> [ShellInput.Action] {
        let before = held.removeValue(forKey: slot) ?? [:]
        return Self.unique(before.sorted { $0.key < $1.key }.map(\.value))
    }

    /// Forgets every phone (input paused while a game launches) and returns the actions that were still held.
    public mutating func resetAll() -> [ShellInput.Action] {
        let all = held
        held.removeAll()
        var actions: [ShellInput.Action] = []
        for slot in all.keys.sorted() {
            actions.append(contentsOf: Self.unique((all[slot] ?? [:]).sorted { $0.key < $1.key }.map(\.value)))
        }
        return Self.unique(actions)
    }

    public static func isDirection(_ action: ShellInput.Action) -> Bool {
        switch action {
        case .left, .right, .up, .down: return true
        default: return false
        }
    }

    /// What is held on one slot, for tests.
    public func heldActions(slot: Int) -> [ShellInput.Action] {
        Self.unique((held[slot] ?? [:]).sorted { $0.key < $1.key }.map(\.value))
    }

    private static func unique(_ actions: [ShellInput.Action]) -> [ShellInput.Action] {
        var seen = Set<String>()
        var out: [ShellInput.Action] = []
        for action in actions {
            let key = String(describing: action)
            if seen.insert(key).inserted { out.append(action) }
        }
        return out
    }
}
