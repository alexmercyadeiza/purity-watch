import SwiftUI
import AppKit

struct ServiceSettingsView: View {
    @ObservedObject var controller: FilterController
    @State private var category: ServiceCategory = .social
    @State private var query = ""
    @State private var unlockTarget: ServiceDefinition?
    @State private var actionError: String?

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Typing searches every category; otherwise the selected category is shown.
    private var services: [ServiceDefinition] {
        ServiceCatalog.all.filter {
            searching
                ? $0.name.localizedCaseInsensitiveContains(query) || $0.domains.contains { $0.localizedCaseInsensitiveContains(query) }
                : $0.category == category
        }
    }
    private var explanation: String {
        switch category {
        case .social: return "Allowed services stay open, but posts, images and videos inside them can’t be filtered."
        case .search: return "SafeSearch isn’t enforced on these engines, so they’re blocked by default."
        case .tools: return "These tools can show pages from other sites that the filter can’t inspect."
        case .always: return "Proxies and other bypass routes. These can’t be unlocked."
        }
    }
    private func shortName(_ category: ServiceCategory) -> String {
        switch category {
        case .social: return "Social"
        case .search: return "Search"
        case .tools: return "Tools"
        case .always: return "Always on"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose what stays blocked. Unlocking a service requires your PIN.")
                .font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            if controller.protectionPaused {
                Label("Blocking is paused. Changes apply when protection resumes.", systemImage: "pause.circle.fill")
                    .font(.callout).foregroundStyle(.orange)
            } else if controller.configurationEnabled != true || controller.extensionEnabled != true {
                Label("Protection isn’t confirmed active. Turn it on from the main page.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
            if let error = controller.protectedPINStatus?.serviceError ?? actionError {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search all services", text: $query)
                        .textFieldStyle(.plain).accessibilityLabel("Find a service")
                    if searching {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.fill.quinary, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))

                if !searching {
                    FullWidthSegmentedControl(
                        labels: ServiceCategory.allCases.map(shortName),
                        selection: Binding(
                            get: { ServiceCategory.allCases.firstIndex(of: category) ?? 0 },
                            set: { category = ServiceCategory.allCases[$0] }))
                    .accessibilityLabel("Category")
                    Text(explanation).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(services.enumerated()), id: \.element.id) { index, service in
                        if index > 0 { Divider().padding(.leading, 46) }
                        serviceRow(service)
                    }
                    if services.isEmpty {
                        Text("No matching services").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(28)
                    }
                }
            }
            .frame(height: 330)
            .background(.fill.quinary, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
            .clipShape(.rect(cornerRadius: 10))

            HStack(spacing: 5) {
                Image(systemName: "shield.lefthalf.filled")
                Text(controller.protectionEnabled ? "Core protection stays on" : "Turn on protection to apply blocks")
                InfoButton(systemImage: "info.circle", label: "More information",
                           text: "Choices are saved across restarts. Changes apply to new connections — restart your browser to close existing ones.")
                Spacer()
                Text("\(services.count) \(services.count == 1 ? "service" : "services")")
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 4)
        }
        .padding(24).frame(width: 440)
        .navigationTitle("Blocked services")
        .onAppear { NSApp.setActivationPolicy(.regular); controller.refresh() }
        .onChange(of: category) { _, _ in actionError = nil }
        .sheet(item: $unlockTarget) { service in ServiceUnlockSheet(controller: controller, service: service) }
    }

    // Neutral wording for the one catalog entry whose name is explicit.
    private func displayName(_ service: ServiceDefinition) -> String {
        service.id == "adult-services" ? "Restricted platforms" : service.name
    }

    private func domainSummary(_ service: ServiceDefinition) -> String {
        if service.id == "adult-services" { return "\(service.domains.count) domains" }
        guard let first = service.domains.first else { return "" }
        let more = service.domains.count - 1
        return more > 0 ? "\(first) and \(more) more" : first
    }

    private func serviceRow(_ service: ServiceDefinition) -> some View {
        let unlocked = controller.unlockedServiceIDs.contains(service.id)
        let known = controller.protectedPINStatus != nil
        return HStack(spacing: 12) {
            Image(systemName: !service.canUnlock ? "lock.shield.fill" : unlocked ? "lock.open.fill" : "lock.fill")
                .font(.system(size: 14))
                .foregroundStyle(unlocked ? Color.green : Color.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName(service))
                Text(domainSummary(service))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(service.id == "adult-services" ? "" : service.domains.joined(separator: "\n"))
            }
            Spacer(minLength: 8)
            if service.canUnlock {
                if !known {
                    ProgressView().controlSize(.small)
                } else {
                    if unlocked {
                        Text("Allowed").font(.caption.weight(.medium)).foregroundStyle(.green)
                    }
                    Button(unlocked ? "Block" : "Unlock…") {
                        actionError = nil
                        if unlocked {
                            controller.setServiceBlocked(service, blocked: true) { result in
                                if case .failure(let error) = result { actionError = error.localizedDescription }
                            }
                        } else { unlockTarget = service }
                    }
                    .controlSize(.small)
                    .accessibilityLabel(unlocked ? "Block \(service.name)" : "Unlock \(service.name)…")
                    .disabled(!controller.canManageServices)
                }
            }
        }
        .padding(.vertical, 9).padding(.horizontal, 12)
    }
}

private struct ServiceUnlockSheet: View {
    @ObservedObject var controller: FilterController
    let service: ServiceDefinition
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var error: String?
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Unlock \(service.name)").font(.title3.weight(.semibold))
            Text(service.category == .search
                 ? "SafeSearch isn’t enforced on this engine. Other blocks stay on."
                 : "Content inside \(service.name) can’t be filtered. Other blocks stay on.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("4-digit PIN", text: $pin).textFieldStyle(.roundedBorder)
                .focused($focused).accessibilityLabel("Service unlock PIN")
                .onSubmit { submit() }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(controller.busy)
                Button("Unlock") { submit() }.buttonStyle(.borderedProminent)
                    .disabled(!PINVault.valid(pin) || controller.busy)
            }
        }.padding(24).frame(width: 360)
            .interactiveDismissDisabled(controller.busy)
            .onAppear { focused = true }
    }
    private func submit() {
        guard PINVault.valid(pin), !controller.busy else { return }
        let candidate = pin; pin = ""
        controller.setServiceBlocked(service, blocked: false, pin: candidate) { result in
            switch result {
            case .success: dismiss()
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }
}

/// Native segmented control whose segments share the full available width.
/// SwiftUI's segmented Picker keeps its intrinsic width on macOS.
private struct FullWidthSegmentedControl: NSViewRepresentable {
    let labels: [String]
    @Binding var selection: Int

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: labels, trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        if control.selectedSegment != selection { control.selectedSegment = selection }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: nsView.intrinsicContentSize.height)
    }

    final class Coordinator: NSObject {
        var selection: Binding<Int>
        init(selection: Binding<Int>) { self.selection = selection }
        @objc func changed(_ sender: NSSegmentedControl) { selection.wrappedValue = sender.selectedSegment }
    }
}
