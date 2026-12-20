import CoreImage
import CoreImage.CIFilterBuiltins
import ShellUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Texts of the phone gamepad panel. The strings live in ShellUI's catalog (`Localizable.xcstrings`, generated from
/// frontend/l10n/*.json under `ios.ui.phoneGamepad*`), so every language of the shell has them.
private func vpText(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: ShellStrings.bundle)
}

/// The iPad-side management sheet of the wireless phone gamepad: room switch, LAN address and QR code for the H5
/// page, PIN and lock controls, and the joined phones with their slot, live button lights and kick button.
public struct VirtualPadPanelView: View {
    public let manager: VirtualPadManager
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss

    public init(manager: VirtualPadManager) {
        self.manager = manager
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: Binding(get: { manager.isRunning }, set: { on in
                        if on { manager.start() } else { manager.stop() }
                    })) {
                        Label(vpText("Phone wireless gamepad"), systemImage: "wifi.router")
                    }
                    .toggleStyle(.switch)
                    .tint(ShellPalette.cream)
                    .accessibilityIdentifier("virtualPad.enable")
                    if let error = manager.lastError, !error.isEmpty {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(ShellPalette.attention)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } footer: {
                    Text(vpText("Serve phones on the same Wi-Fi as P1–P8 controllers."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if manager.isRunning {
                    addressSection
                    pinSection
                    lockSection
                    phoneSection
                }

                injectionSection
                diagnosticsSection
            }
            .scrollContentBackground(.hidden)
            .background(ShellPalette.background)
            .navigationTitle(Text(vpText("Phone wireless gamepad")))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(vpText("Done")) { dismiss() }
                }
            }
        }
        .tint(ShellPalette.cream)
        .preferredColorScheme(.dark)
    }

    // MARK: Sections

    @ViewBuilder private var addressSection: some View {
        Section {
            if let url = manager.qrURL, let code = VirtualPadQR.image(for: url.absoluteString) {
                HStack {
                    Spacer(minLength: 0)
                    Image(decorative: code, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 168, height: 168)
                        .padding(10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityLabel(Text(vpText("QR code for the controller page")))
                    Spacer(minLength: 0)
                }
                .listRowBackground(Color.clear)
            }
            LabeledContent("HTTP") {
                Text(manager.qrURLString)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            LabeledContent("WebSocket") {
                Text(manager.webSocketURLString)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if !manager.otherAddresses.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(vpText("Other addresses"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(manager.otherAddresses, id: \.self) { address in
                        Text("http://\(address):\(manager.httpPort)/")
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
        } header: {
            Text(vpText("Access address"))
        } footer: {
            Text(vpText("Scan to open the controller page on a phone."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var pinSection: some View {
        Section {
            Toggle(isOn: Binding(get: { manager.pinEnabled }, set: { manager.pinEnabled = $0 })) {
                Label(vpText("Require a PIN"), systemImage: "lock")
            }
            .toggleStyle(.switch)
            .tint(ShellPalette.cream)
            .accessibilityIdentifier("virtualPad.pinEnabled")
            if manager.pinEnabled {
                HStack(spacing: 12) {
                    Text(manager.pin)
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        .tracking(8)
                        .foregroundStyle(ShellPalette.cream)
                        .accessibilityIdentifier("virtualPad.pinValue")
                    Spacer(minLength: 8)
                    Button {
                        manager.refreshPin()
                    } label: {
                        Label(vpText("Refresh PIN"), systemImage: "arrow.clockwise")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("virtualPad.refreshPin")
                }
                Toggle(isOn: Binding(get: { manager.includePinInQR }, set: { manager.includePinInQR = $0 })) {
                    Label(vpText("Include PIN in QR code"), systemImage: "qrcode")
                }
                .toggleStyle(.switch)
                .tint(ShellPalette.cream)
                .accessibilityIdentifier("virtualPad.pinInQR")
            }
        } header: {
            Text("PIN")
        } footer: {
            Text(vpText("The PIN is required when a phone joins the room."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var lockSection: some View {
        Section {
            Toggle(isOn: Binding(get: { manager.isLocked }, set: { manager.isLocked = $0 })) {
                Label(vpText("Lock room"), systemImage: "lock.shield")
            }
            .toggleStyle(.switch)
            .tint(ShellPalette.cream)
            .accessibilityIdentifier("virtualPad.lock")
        } footer: {
            Text(vpText("No new phones can join while the room is locked."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var phoneSection: some View {
        Section {
            if manager.clients.isEmpty {
                Text(vpText("No phones connected"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(manager.clients) { client in
                    VirtualPadClientRow(client: client, now: Date()) {
                        manager.kick(slot: client.slot)
                    }
                }
            }
        } header: {
            Text(vpText("Connected phones"))
        } footer: {
            Text(vpText("Up to eight phones can join. Physical controllers keep their own slots."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var injectionSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(injectionColor)
                    .frame(width: 10, height: 10)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(vpText("Game injection"))
                        .font(.subheadline.weight(.semibold))
                    Text(injectionText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var injectionColor: Color {
        switch manager.injectionState {
        case .ready, .proxy: return ShellPalette.ready
        case .unsupported: return ShellPalette.attention
        case .none: return ShellPalette.muted
        }
    }

    private var injectionText: String {
        switch manager.injectionState {
        case .ready: return vpText("Direct injection ready")
        case .proxy: return vpText("Compatibility proxy injection ready")
        case .unsupported: return vpText("Injection unavailable: the running framework does not export the pad hooks.")
        case .none: return vpText("Waiting for a game")
        }
    }

    // MARK: Diagnostics

    @ViewBuilder private var diagnosticsSection: some View {
        Section {
            LabeledContent(vpText("Injection mode")) {
                Text(injectionModeText)
                    .font(.footnote.monospaced())
                    .foregroundStyle(injectionColor)
                    .accessibilityIdentifier("virtualPad.diag.mode")
            }
            LabeledContent(vpText("Active virtual pads")) {
                Text(verbatim: "\(manager.diagnostics.activeProxies) / \(manager.diagnostics.allocatedProxies)")
                    .font(.footnote.monospacedDigit())
                    .accessibilityIdentifier("virtualPad.diag.active")
            }
            LabeledContent(vpText("Controller list queries")) {
                Text(verbatim: "\(manager.diagnostics.controllerQueries)")
                    .font(.footnote.monospacedDigit())
                    .accessibilityIdentifier("virtualPad.diag.queries")
            }
            LabeledContent(vpText("Handlers attached")) {
                Text(verbatim: "\(manager.diagnostics.handlersAttached)")
                    .font(.footnote.monospacedDigit())
                    .accessibilityIdentifier("virtualPad.diag.handlers")
            }
            LabeledContent(vpText("valueChangedHandler calls")) {
                Text(verbatim: "\(manager.diagnostics.handlerCalls)")
                    .font(.footnote.monospacedDigit())
                    .accessibilityIdentifier("virtualPad.diag.calls")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(vpText("Recent events"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if manager.diagnostics.events.isEmpty {
                    Text(vpText("No events yet"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(manager.diagnostics.events.indices, id: \.self) { index in
                        Text(manager.diagnostics.events[index])
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("virtualPad.diag.events")
            Button {
                copyDiagnostics()
            } label: {
                Label(copied ? vpText("Copied") : vpText("Copy diagnostics log"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("virtualPad.copyDiag")
        } header: {
            Text(vpText("Live diagnostics"))
        }
    }

    private var injectionModeText: String {
        switch manager.injectionState {
        case .none: return vpText("Waiting for a game")
        case .ready: return vpText("Direct write")
        case .proxy: return vpText("Compatibility proxy")
        case .unsupported: return vpText("Unavailable")
        }
    }

    private func copyDiagnostics() {
        let text = VirtualPadDiagnostics.report(diagnostics: manager.diagnostics, injectionState: manager.injectionState)
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// One joined phone: slot badge, name, kick button, live button lights and heartbeat readout.
private struct VirtualPadClientRow: View {
    let client: VirtualPadManager.Client
    let now: Date
    let onKick: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(verbatim: "P\(client.slot)")
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(ShellPalette.cream.opacity(0.18), in: Capsule())
                    .foregroundStyle(ShellPalette.cream)
                Text(client.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(role: .destructive, action: onKick) {
                    Text(vpText("Kick"))
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("virtualPad.kick.\(client.slot)")
            }
            VirtualPadIndicators(state: client.state)
            HStack(spacing: 14) {
                Text(client.latencyMs.map { String(format: "%.0f ms", $0) } ?? "—")
                    .monospacedDigit()
                Text(String(format: vpText("%.1f s ago"), max(0, now.timeIntervalSince(client.lastHeartbeat))))
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("virtualPad.client.\(client.slot)")
    }
}

/// The 16 button lights of one phone and its two sticks, all fed live from the last `state` frame.
private struct VirtualPadIndicators: View {
    let state: VirtualPadState

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 4)], alignment: .leading, spacing: 4) {
            ForEach(VirtualPadButtons.namedButtons) { item in
                let lit = state.buttons.contains(item.button)
                Text(item.name)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 5)
                    .frame(minWidth: 30, minHeight: 22)
                    .background(lit ? ShellPalette.ready.opacity(0.9) : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(lit ? Color.black : Color.white.opacity(0.6))
            }
        }
        HStack(spacing: 14) {
            axis("L", x: state.lx, y: state.ly)
            axis("R", x: state.rx, y: state.ry)
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private func axis(_ label: String, x: Float, y: Float) -> some View {
        Text(verbatim: "\(label) \(String(format: "%+.2f", x)), \(String(format: "%+.2f", y))")
    }
}

/// QR codes through CoreImage's built-in generator; no third-party dependency.
private enum VirtualPadQR {
    static func image(for string: String) -> CGImage? {
        guard let data = string.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext(options: nil)
        return context.createCGImage(scaled, from: scaled.extent)
    }
}
