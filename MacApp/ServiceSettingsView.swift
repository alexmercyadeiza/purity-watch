import SwiftUI
import AppKit

struct ServiceSettingsView: View {
    @ObservedObject var controller: FilterController
    @State private var category: ServiceCategory = .social
    @State private var query = ""
    @State private var unlockTarget: ServiceDefinition?
    @State private var actionError: String?

    private var services: [ServiceDefinition] {
        ServiceCatalog.all.filter {
            $0.category == category && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) ||
                $0.domains.contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }
    private var explanation: String {
        switch category {
        case .social: return "Allow a service without turning off adult-site blocking. PW cannot filter individual posts, images or videos inside an allowed service."
        case .search: return "These extra search-engine blocks are optional. SafeSearch is not enforced for engines listed here."
        case .tools: return "These tools can display or relay content from other websites. Unlocking them can expose content the domain filter cannot inspect."
        case .always: return "These adult-site and bypass restrictions stay on when you unlock a service. Adult-domain feeds and supported SafeSearch routes remain separate protections."
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Blocked services").font(.title2.weight(.semibold))
                    Text("Choose extra blocks. Unlocking requires your PIN.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if controller.busy { ProgressView().controlSize(.small) }
                else {
                    Button { controller.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).accessibilityLabel("Refresh service settings")
                }
            }
            if controller.protectionPaused {
                Label("All blocking is paused. These choices take effect when protection resumes.", systemImage: "pause.circle")
                    .foregroundStyle(.orange).font(.callout)
            } else if controller.configurationEnabled != true || controller.extensionEnabled != true {
                Text("Protection is not confirmed active. Enable it in the main window.")
                    .foregroundStyle(.orange).font(.callout)
            }
            if let error = controller.protectedPINStatus?.serviceError ?? actionError {
                Text(error).font(.callout).foregroundStyle(.orange)
            }
            Picker("Service category", selection: $category) {
                ForEach(ServiceCategory.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Text(explanation).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).frame(minHeight: 48, alignment: .topLeading)
            TextField("Find a service in this category", text: $query)
                .textFieldStyle(.roundedBorder).accessibilityLabel("Find a service")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(services) { service in
                        serviceRow(service)
                        Divider()
                    }
                    if services.isEmpty {
                        Text("No matching services in this category.")
                            .foregroundStyle(.secondary).padding(24)
                    }
                }
            }.frame(height: 350)
            HStack {
                Label(controller.protectionEnabled ? "Adult-domain protection stays on" : "Enable protection to apply blocking", systemImage: "shield.lefthalf.filled")
                Spacer()
                Text("\(services.count) services")
            }.font(.caption).foregroundStyle(.secondary)
            Text("Choices survive restarts. Changes affect new connections; restart your browser to close existing ones.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(24).frame(width: 620)
        .onAppear { NSApp.setActivationPolicy(.regular); controller.refresh() }
        .onChange(of: category) { _, _ in query = ""; actionError = nil }
        .sheet(item: $unlockTarget) { service in ServiceUnlockSheet(controller: controller, service: service) }
    }

    private func serviceRow(_ service: ServiceDefinition) -> some View {
        let unlocked = controller.unlockedServiceIDs.contains(service.id)
        let known = controller.protectedPINStatus != nil
        return HStack(spacing: 12) {
            Image(systemName: !service.canUnlock ? "shield.fill" : unlocked ? "lock.open" : "lock")
                .foregroundStyle(unlocked ? Color.green : Color.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(service.name).font(.body.weight(.medium))
                Text(service.domains.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(service.domains.joined(separator: "\n"))
            }
            Spacer(minLength: 8)
            if service.canUnlock {
                Text(!known ? "Checking…" : unlocked ? "Unlocked" : "Blocked")
                    .font(.caption).foregroundStyle(unlocked ? Color.green : Color.secondary)
                Button(unlocked ? "Block" : "Unlock…") {
                    actionError = nil
                    if unlocked {
                        controller.setServiceBlocked(service, blocked: true) { result in
                            if case .failure(let error) = result { actionError = error.localizedDescription }
                        }
                    } else { unlockTarget = service }
                }
                .accessibilityLabel(unlocked ? "Block \(service.name)" : "Unlock \(service.name)…")
                .frame(width: 85).disabled(!controller.canManageServices)
            } else { Text("Always blocked").font(.caption).foregroundStyle(.secondary) }
        }.padding(.vertical, 12).padding(.horizontal, 4)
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
        VStack(alignment: .leading, spacing: 16) {
            Label("Unlock \(service.name)", systemImage: "lock.open")
                .font(.title3.weight(.semibold))
            Text("Enter your PIN to allow this service and its listed domains. Other service blocks and adult-domain protection stay on.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(service.category == .search ? "SafeSearch is not enforced for this engine." :
                "PW cannot filter individual posts, images or videos inside this service.")
                .font(.caption).foregroundStyle(.secondary)
            SecureField("4-digit PIN", text: $pin).textFieldStyle(.roundedBorder)
                .focused($focused).accessibilityLabel("Service unlock PIN")
                .onSubmit { submit() }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Text("Saved until you block it again.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(controller.busy)
                Button("Unlock") { submit() }.buttonStyle(.borderedProminent)
                    .disabled(!PINVault.valid(pin) || controller.busy)
            }
        }.padding(24).frame(width: 430)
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
