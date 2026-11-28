import SwiftUI
import AppKit
import Carbon
import Combine
import ServiceManagement

@main
struct PurityWatchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var controller = FilterController.shared
    @StateObject private var navigation = AppNavigation()

    var body: some Scene {
        Window("Purity Watch", id: "dashboard") {
            NavigationStack(path: $navigation.path) {
                Dashboard(controller: controller)
                    .navigationDestination(for: AppRoute.self) { route in
                        switch route {
                        case .services: ServiceSettingsView(controller: controller)
                        }
                    }
            }
        }
        .defaultSize(width: 530, height: 590)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("Close to menu bar") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        MenuBarExtra {
            ShieldMenu(controller: controller, navigation: navigation)
        } label: {
            Image(nsImage: Self.menuBarShield)
                .accessibilityLabel("Purity Watch — \(controller.headline)")
        }
    }

    // MenuBarExtra uses the NSImage's intrinsic size. Its default SF Symbol
    // rendering was smaller than the neighboring macOS status items.
    private static let menuBarShield: NSImage = {
        let symbol = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: nil)!
        let image = symbol.withSymbolConfiguration(.init(pointSize: 15, weight: .regular)) ?? symbol
        let aspectRatio = image.size.width / image.size.height
        image.size = NSSize(width: 15 * aspectRatio, height: 15)
        image.isTemplate = true
        return image
    }()
}

enum AppRoute: Hashable { case services }

/// In-window navigation shared with the menu bar so it can open a specific page.
final class AppNavigation: ObservableObject {
    @Published var path: [AppRoute] = []
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async {
            if !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        sender.setActivationPolicy(.accessory)
        return false
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { FilterController.shared.openDashboard?() }
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Let macOS log out/restart/shut down normally. The filter has a separate lifecycle.
        let reason = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
        if let reason, [kAEShutDown, kAERestart, kAEReallyLogOut, kAELogOut].contains(reason) {
            return .terminateNow
        }
        // Dock Quit / Command-Q dismiss the dashboard but keep MenuBarExtra
        // alive. Deactivation is a separate, PIN-authenticated operation.
        FilterController.shared.showPINPrompt = false
        for window in sender.windows where window.styleMask.contains(.titled) && window.parent == nil {
            window.close()
        }
        sender.setActivationPolicy(.accessory)
        return .terminateCancel
    }
}

private struct ShieldMenu: View {
    @ObservedObject var controller: FilterController
    @ObservedObject var navigation: AppNavigation
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text(controller.headline)
        Text(controller.pinReady ? "PIN protection is set" : "PIN setup needed")
        Divider()
        Button("Open Purity Watch") { navigation.path = []; show() }
        Button("Manage blocked services…") { navigation.path = [.services]; show() }
        if controller.configurationEnabled == true && !controller.protectionPaused {
            Button(controller.pinReady ? "Pause with PIN…" : "Set up PIN…") { navigation.path = []; show(); controller.presentDeactivation() }
                .disabled(controller.busy)
        } else if controller.configurationEnabled == false || controller.protectionPaused {
            Button(controller.pinReady ? "Activate protection" : "Set up PIN…") {
                show()
                if controller.pinReady { controller.activate() }
            }.disabled(controller.busy)
        }
        Divider()
        Button("Close to menu bar") { NSApp.terminate(nil) }
    }
    private func show() {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "dashboard")
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct Dashboard: View {
    @ObservedObject var controller: FilterController
    @Environment(\.openWindow) private var openWindow
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var setupError = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if let message = controller.message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            protection
            Panel("Services") {
                NavigationLink(value: AppRoute.services) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(controller.protectedPINStatus == nil ? "Checking services…" :
                                "\(controller.blockedServiceCount) of \(ServiceCatalog.optional.count) blocked")
                            Text("YouTube, Instagram, Reddit, X and more")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Manage blocked services")
            }
            FeedUpdateSummary(controller: controller)
            footer
        }
        .padding(24).frame(width: 440)
        .navigationTitle("Purity Watch")
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            controller.openDashboard = {
                NSApp.setActivationPolicy(.regular)
                openWindow(id: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
            }
            controller.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in controller.refresh() }
        .sheet(isPresented: $controller.showPINPrompt) { DeactivateSheet(controller: controller) }
    }

    private var statusColor: Color {
        if controller.protectionEnabled && !controller.needsPolicyUpdate { return .green }
        if controller.configurationEnabled == true { return .orange }
        return .secondary
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(controller.protectionEnabled ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Purity Watch").font(.title2.weight(.semibold))
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(controller.headline).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if controller.busy {
                ProgressView().controlSize(.small)
            } else {
                Button { controller.refresh() } label: { Label("Refresh status", systemImage: "arrow.clockwise") }
                    .buttonStyle(.borderless).font(.callout)
                    .help("Re-check protection status with macOS")
            }
        }
    }

    @ViewBuilder private var protection: some View {
        if !controller.pinReady {
            Panel("Set up PIN") {
                Text("Choose four digits. You’ll need this PIN to turn protection off. There is no in-app reset.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    SecureField("PIN", text: $pin).accessibilityLabel("New four digit PIN")
                    SecureField("Confirm", text: $confirmation).accessibilityLabel("Confirm four digit PIN")
                }.textFieldStyle(.roundedBorder)
                HStack {
                    if !setupError.isEmpty { Text(setupError).foregroundStyle(.red).font(.callout) }
                    Spacer()
                    Button("Save PIN") {
                        guard pin == confirmation else { setupError = "The PINs do not match."; return }
                        do {
                            try controller.savePIN(pin)
                            pin = ""; confirmation = ""; setupError = ""
                        } catch { setupError = error.localizedDescription }
                    }.buttonStyle(.borderedProminent)
                        .disabled(controller.busy || !controller.pinStorageAvailable || !PINVault.valid(pin) || !PINVault.valid(confirmation))
                }
            }
        } else {
            Panel("Protection") {
                HStack {
                    Label(controller.pinEnforcementText, systemImage: "lock.fill")
                        .font(.callout)
                    Spacer()
                    if controller.configurationEnabled == true && !controller.protectionPaused {
                        Button("Pause…") { controller.presentDeactivation() }
                            .disabled(controller.busy || controller.protectedPINStatus?.configured != true)
                    } else if controller.configurationEnabled == false || controller.protectionPaused {
                        Button(controller.protectionPaused ? "Resume" : "Activate") { controller.activate() }
                            .buttonStyle(.borderedProminent).disabled(controller.busy)
                    }
                }
                if controller.configurationEnabled == true && (controller.extensionEnabled == false || controller.needsPolicyUpdate) {
                    Divider()
                    HStack {
                        Text(controller.needsPolicyUpdate ? "Update ready" : "macOS approval pending")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(controller.needsPolicyUpdate ? "Apply update…" : "Finish activation…") { controller.activate() }
                            .buttonStyle(.borderedProminent).disabled(controller.busy)
                    }
                }
                if !controller.protectionEnabled {
                    Text(controller.statusDetail).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text("Keeps running from the menu bar when closed.")
                InfoButton(systemImage: "info.circle", label: "More information", text: """
                    \(controller.loginStatus)

                    SafeSearch enforcement works across browsers on supported search engines. No filter catches everything.

                    The background service verifies your PIN. Administrator-resistant removal protection requires device management.
                    """)
            }
            .foregroundStyle(.secondary)
            if SMAppService.mainApp.status != .enabled {
                Text(controller.loginStatus).foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }
}

/// A titled, rounded group in the style of macOS grouped settings.
struct Panel<Accessory: View, Content: View>: View {
    let title: String
    let accessory: Accessory
    let content: Content

    init(_ title: String, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                accessory
            }
            .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 10) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.fill.quinary, in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        }
    }
}

extension Panel where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, accessory: { EmptyView() }, content: content)
    }
}

private struct FeedUpdateSummary: View {
    @ObservedObject var controller: FilterController
    var body: some View {
        Panel("Filter lists") {
            HStack(spacing: 6) {
                if controller.feedStatus?.updating == true { ProgressView().controlSize(.mini) }
                Button("Check now") { controller.refreshFeeds(checkNow: true) }
                    .buttonStyle(.borderless).font(.caption)
                    .disabled(controller.feedStatus == nil || controller.feedStatus?.updating == true ||
                              (controller.feedStatus?.manualCheckAvailableAt ?? .distantPast) > Date())
                    .help("Automatic checks run daily. Manual checks are available once every five minutes.")
            }
        } content: {
            if let status = controller.feedStatus {
                HStack {
                    Text("Rules")
                    Spacer()
                    Text(status.mergedCount.formatted()).monospacedDigit().foregroundStyle(.secondary)
                }
                ForEach(status.sources, id: \.name) { source in
                    Divider()
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(source.name)
                            Spacer()
                            Text(source.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Group {
                            if let checked = source.checked {
                                Text("Checked \(checked.formatted(date: .abbreviated, time: .shortened)) · dated \(source.published.formatted(date: .abbreviated, time: .omitted))")
                            } else {
                                Text("Bundled list · waiting for first check")
                            }
                        }.font(.caption).foregroundStyle(.secondary)
                        if let error = source.error { Text(error + " Retrying in about an hour.").font(.caption).foregroundStyle(.orange) }
                        if Date().timeIntervalSince(source.published) > 3 * 86400 {
                            Text("This source is over three days old.").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                if let error = status.storageError { Text(error).font(.caption).foregroundStyle(.orange) }
                if status.updating { Text("Checking sources… protection stays on.").font(.caption).foregroundStyle(.secondary) }
                Divider()
            }
            HStack {
                Text(controller.feedStatus?.running == true ? "Updates daily" : controller.feedStatusMessage)
                    .help(controller.feedStatusMessage)
                Spacer()
                NotificationStatus(notifications: controller.notifications)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct NotificationStatus: View {
    @ObservedObject var notifications: UpdateNotifications
    private var tooltip: String {
        guard let sent = notifications.lastSubmitted else { return notifications.statusText }
        return notifications.statusText + "\nLast alert: \(sent.formatted(date: .abbreviated, time: .shortened))"
    }
    var body: some View {
        HStack(spacing: 6) {
            if !notifications.allowed {
                Button("Enable alerts") { notifications.requestPermission() }
                    .buttonStyle(.borderless)
            }
            InfoButton(systemImage: notifications.allowed ? "bell" : "bell.slash",
                       label: notifications.statusText, text: tooltip)
        }
    }
}

/// A small icon that shows its details in a popover on click (and a tooltip on hover).
struct InfoButton: View {
    let systemImage: String
    let label: String
    let text: String
    @State private var shown = false
    var body: some View {
        Button { shown.toggle() } label: { Image(systemName: systemImage) }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help(text)
            .accessibilityLabel(label)
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                Text(text)
                    .font(.callout)
                    .frame(width: 260, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
            }
    }
}

private struct DeactivateSheet: View {
    @ObservedObject var controller: FilterController
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var error = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pause protection").font(.title3.weight(.semibold))
            Text("Enter your PIN to pause blocking. The service and daily updates keep running. Restarting the filter or Mac resumes blocking; SafeSearch stays on.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("4-digit PIN", text: $pin).textFieldStyle(.roundedBorder)
                .focused($focused).accessibilityLabel("Deactivation PIN")
                .onSubmit { submit() }
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Keep on") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Pause") { submit() }
                    .disabled(!PINVault.valid(pin) || controller.busy)
            }
        }.padding(24).frame(width: 360)
            .interactiveDismissDisabled(controller.busy)
            .onAppear { focused = true }
    }
    private func submit() {
        guard PINVault.valid(pin), !controller.busy else { return }
        let candidate = pin
        pin = ""
        controller.deactivate(pin: candidate) { result in
            switch result {
            case .success: dismiss()
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }
}
