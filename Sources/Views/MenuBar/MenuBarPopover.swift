import SwiftUI

/// The window shown when the menu bar item is clicked.
struct MenuBarPopover: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(NetworkMonitor.self) private var monitor
    @Environment(ProcessorMonitor.self) private var processor
    @Environment(UsageStore.self) private var usageStore
    @Environment(\.openWindow) private var openWindow
    /// The panel hosting this view, used to dismiss it like a system menu does.
    @State private var hostWindow: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            speeds
                .padding(.horizontal, 16)
            sparkline
                .padding(.horizontal, 16)
                .padding(.top, 10)

            Divider()
                .padding(.top, 14)
                .padding(.horizontal, 10)

            details
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

            Divider()
                .padding(.horizontal, 10)

            processorSection
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)

            Divider()
                .padding(.horizontal, 10)

            footer
                .padding(.horizontal, 5)
                .padding(.vertical, 5)
        }
        .frame(width: 300)
        .background(HostingWindowReader(window: $hostWindow))
        .task {
            // The top process needs the process table; sampled only while the panel is open.
            await processor.trackProcesses()
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(spacing: 8) {
            Text("Taskmanager")
                .font(.headline)
            Spacer()
            Label {
                Text(monitor.status.localizedName)
            } icon: {
                Image(systemName: monitor.status.systemImage)
                    .foregroundStyle(monitor.status == .connected ? Color.secondary : Color.orange)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    /// Equal-width columns aligned to the panel's leading margin, like the main window's panels.
    private var speeds: some View {
        SpeedPanel(items: [
            SpeedPanelItem(.download, bytesPerSecond: monitor.downloadRate),
            SpeedPanelItem(.upload, bytesPerSecond: monitor.uploadRate),
        ], size: .small)
    }

    private var sparkline: some View {
        // Redraws are driven by new samples; no separate timer is needed.
        let now = monitor.samples.last?.date ?? .now
        return TrafficChart(samples: monitor.series(for: .minute, now: now, maxPoints: 60), domain: GraphTimeRange.minute.domain(endingAt: now), compact: true)
            .frame(height: 44)
            .accessibilityHidden(true)
    }

    private var details: some View {
        VStack(spacing: 0) {
            TransferRow(title: "This Session", received: monitor.sessionReceived, sent: monitor.sessionSent)
                .help(Text("Transferred since monitoring started"))
            TransferRow(title: "Today", received: usageStore.today.bytesReceived, sent: usageStore.today.bytesSent)
            PopoverRow(title: "Interface", value: interfaceDescription)
        }
    }

    private var processorSection: some View {
        let current = processor.current
        let now = processor.samples.last?.date ?? .now
        return VStack(alignment: .leading, spacing: 10) {
            SpeedPanel(items: [
                .cpuTotal(current.total),
                SpeedPanelItem(.user, fraction: current.user),
                SpeedPanelItem(.system, fraction: current.system),
            ], size: .small)
            CPUChart(samples: processor.series(for: .minute, now: now, maxPoints: 60), domain: GraphTimeRange.minute.domain(endingAt: now), compact: true)
            .frame(height: 36)
            .accessibilityHidden(true)

            topProcessRow
        }
    }

    private var topProcessRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Top Process")
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            if let top = processor.topProcesses(1).first {
                ProcessIcon(entry: top, size: 14)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                Text(top.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(Text(top.displayApplicationName))
                Text(ProcessFormat.cpu(top))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .layoutPriority(1)
            } else {
                Text(processor.processesUpdated == nil ? "Measuring…" : "—")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.vertical, 3)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuItemButton("Open Taskmanager") {
                openMainWindow()
            }

            MenuItemButton("Settings…", shortcut: ",") {
                showSettings()
            }

            Divider()
                .padding(.horizontal, 5)
                .padding(.vertical, 5)

            MenuItemButton("Quit Taskmanager", shortcut: "q") {
                NSApp.terminate(nil)
            }
        }
    }

    private var interfaceDescription: String {
        guard monitor.status != .disconnected else {
            return String(localized: "None", comment: "No active interface")
        }
        guard let interface = monitor.activeInterface else {
            return monitor.primaryInterfaceName ?? "—"
        }
        return interface.nameWithIdentifier
    }

    private func openMainWindow() {
        // Close the menu bar panel first, as choosing a system menu item does,
        // so it doesn't linger (and redraw its hover state) behind the new window.
        hostWindow?.close()
        NSApp.activate()
        openWindow(id: WindowID.main)
    }

    private func showSettings() {
        hostWindow?.close()
        AppEnvironment.activateAsRegularApp()
        openWindow(id: WindowID.settings)
    }
}

private struct PopoverRow: View {
    let title: LocalizedStringKey
    let value: String
    var help: LocalizedStringKey?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.callout)
        .padding(.vertical, 3)
        .help(help.map { Text($0) } ?? Text(verbatim: ""))
    }
}

/// Download and upload totals on one row, with the series' colored arrows.
private struct TransferRow<Value: BinaryInteger>: View {
    let title: LocalizedStringKey
    let received: Value
    let sent: Value

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            amount(.download, received)
            amount(.upload, sent)
        }
        .font(.callout)
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text("Downloaded \(received.formattedBytes), uploaded \(sent.formattedBytes)", comment: "Transfer totals for accessibility"))
    }

    private func amount(_ direction: TrafficDirection, _ bytes: Value) -> some View {
        HStack(spacing: 2) {
            Image(systemName: direction.systemImage)
                .foregroundStyle(direction.color)
                .fontWeight(.semibold)
                .imageScale(.small)
            Text(bytes.formattedBytes)
                .monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// A popover row that behaves like a macOS menu item: when chosen, its highlight
/// blinks off and back on once, and only then is the action performed (which
/// typically closes the popover), mirroring `NSMenu`'s selection feedback.
private struct MenuItemButton: View {
    let title: LocalizedStringKey
    var shortcut: KeyEquivalent?
    let action: () -> Void

    /// Forces the highlight on/off during the selection blink; `nil` means normal hover behavior.
    @State private var highlightOverride: Bool?

    init(_ title: LocalizedStringKey, shortcut: KeyEquivalent? = nil, action: @escaping () -> Void) {
        self.title = title
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(title) {
            // Ignore repeat clicks while the blink is running.
            guard highlightOverride == nil else { return }
            Task {
                highlightOverride = false
                try? await Task.sleep(for: .milliseconds(80))
                highlightOverride = true
                try? await Task.sleep(for: .milliseconds(80))
                action()
                highlightOverride = nil
            }
        }
        .buttonStyle(MenuItemButtonStyle(highlightOverride: highlightOverride))
        .keyboardShortcut(shortcut.map { KeyboardShortcut($0) })
    }
}

/// Full-width button that mimics a standard macOS menu item: body font,
/// 22 pt row, and a subtle gray rounded highlight on hover (as in system menu bar windows).
private struct MenuItemButtonStyle: ButtonStyle {
    var highlightOverride: Bool?

    func makeBody(configuration: Configuration) -> some View {
        MenuItemRow(configuration: configuration, highlightOverride: highlightOverride)
    }

    private struct MenuItemRow: View {
        let configuration: ButtonStyleConfiguration
        let highlightOverride: Bool?
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        private var isHighlighted: Bool {
            if let highlightOverride { return highlightOverride }
            return isEnabled && (isHovering || configuration.isPressed)
        }

        var body: some View {
            configuration.label
                .font(.body)
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .padding(.horizontal, 11)
                .background {
                    // Always in the hierarchy (toggled by opacity) and never animated,
                    // so the highlight snaps on/off like a system menu item instead of fading or flickering.
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(.quaternary)
                        .opacity(isHighlighted ? 1 : 0)
                }
                .transaction { $0.animation = nil }
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
                // The panel's content is reused between openings; don't come back highlighted.
                .onDisappear { isHovering = false }
        }
    }
}

/// Exposes the `NSWindow` hosting a SwiftUI view (here, the `MenuBarExtra` panel).
private struct HostingWindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> WindowTrackingView {
        let view = WindowTrackingView()
        view.onWindowChange = { window = $0 }
        return view
    }

    func updateNSView(_ nsView: WindowTrackingView, context: Context) {}

    final class WindowTrackingView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }
}

#Preview {
    MenuBarPopover()
        .appEnvironment(AppEnvironment.shared)
}
