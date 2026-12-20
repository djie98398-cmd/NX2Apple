import SwiftUI

private struct ShellVirtualPadPanelKey: EnvironmentKey {
    nonisolated(unsafe) static let defaultValue: (@MainActor () -> AnyView)? = nil
}

extension EnvironmentValues {
    /// The phone wireless gamepad panel, supplied by the host (ShellHostView builds it from ShellControllers). Nil
    /// where no host provides it, such as the demo app's previews; `ControllersView` then hides its card.
    public var shellVirtualPadPanel: (@MainActor () -> AnyView)? {
        get { self[ShellVirtualPadPanelKey.self] }
        set { self[ShellVirtualPadPanelKey.self] = newValue }
    }
}
