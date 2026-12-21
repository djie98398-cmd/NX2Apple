import Foundation

/// The engine's `DM_PAD_MAP` (engine/dm/host/input_map.h): `"A=B,B=A,X=none,..."` remaps the 16 standard buttons
/// after a GameController pad has been read. The shell exports the player's Controller → Button mapping there
/// (`ShellHostModel`, `PadMap.merged`), and `DmGamepad.m`'s `pad_report` runs `pad_map_apply(&g_padmap, m)` on
/// every GCController, our compatibility proxy included.
///
/// The other two phone rails never see it: the direct rail (`dm_pad_set_player` in hle_hid.c) takes the raw mask,
/// and the library maps phone buttons itself (`VirtualPadShellInput`). So a player who left the shell's global
/// "Swap A and B" on (`DM_PAD_MAP=A=B,B=A`) saw the proxy rail swap A and B while X and Y stayed put, and the
/// library and direct rail stayed normal. The manager now hands the proxy the inverse of the map: the engine's
/// `pad_map_apply` turns it back into the phone's own Switch A/B/X/Y, and all three rails agree.
public struct VirtualPadPadMap: Sendable, Equatable {
    /// The 16 standard buttons in the engine's `pad_map` order (input_map.h `im_names[0..15]`).
    public static let names = ["A", "B", "X", "Y", "LS", "RS", "L", "R", "ZL", "ZR", "Plus", "Minus", "Left", "Up", "Right", "Down"]

    /// Destination button index for each source button, -1 when the source is dropped ("none").
    public private(set) var to: [Int]

    public init() {
        to = Array(0..<Self.names.count)
    }

    /// Parses a `DM_PAD_MAP` value the way `pad_map_parse` does: comma-separated `name=name` / `name=none`, names
    /// case-insensitive, malformed entries skipped, unnamed buttons keep their default. Nil or empty is identity.
    public init(spec: String?) {
        self.init()
        guard let spec, !spec.isEmpty else { return }
        for raw in spec.split(separator: ",", omittingEmptySubsequences: true) {
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = entry.firstIndex(of: "=") else { continue }
            let source = Self.index(of: String(entry[..<eq]))
            let target = String(entry[entry.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            guard let source else { continue }
            if target.lowercased() == "none" {
                to[source] = -1
            } else if let dest = Self.index(of: target) {
                to[source] = dest
            }
        }
    }

    /// The map the running game's engine reads: `DM_PAD_MAP` from the process environment (ShellMain.m sets it with
    /// setenv before dlopen; clear_game_env removes it between games).
    public static var current: VirtualPadPadMap {
        VirtualPadPadMap(spec: getenv("DM_PAD_MAP").map { String(cString: $0) })
    }

    public var isIdentity: Bool {
        to == Array(0..<Self.names.count)
    }

    /// True when the map moves at least one of A, B, X, Y (what a phone player notices as swapped face buttons).
    public var remapsFaceButtons: Bool {
        (0..<4).contains { to[$0] != $0 }
    }

    /// The mask to send into the proxy so that after the engine's `pad_map_apply` the game sees `buttons`. For each
    /// wanted destination button the first source that maps to it is pressed (an identity source is preferred, so an
    /// untouched button stays untouched). A destination no source maps to cannot reach the game and is dropped.
    public func compensated(_ buttons: VirtualPadButtons) -> VirtualPadButtons {
        guard !isIdentity else { return buttons }
        var out: UInt64 = 0
        for wanted in 0..<16 where buttons.rawValue & (1 << UInt64(wanted)) != 0 {
            guard let source = source(for: wanted) else { continue }
            out |= 1 << UInt64(source)
        }
        return VirtualPadButtons(rawValue: out)
    }

    /// First source button that `pad_map_apply` turns into `destination`; the identity source wins when it exists.
    public func source(for destination: Int) -> Int? {
        if to.indices.contains(destination), to[destination] == destination { return destination }
        return to.firstIndex(of: destination)
    }

    /// Lower-cased lookup of one `im_names` entry.
    public static func index(of name: String) -> Int? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return names.firstIndex { $0.lowercased() == key }
    }
}
