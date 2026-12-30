import SwiftUI

struct GeneralPage: View {
    let permissions: PermissionManager

    var body: some View {
        SettingsPageScaffold {
            PermissionsSection(permissions: permissions)
            AboutSection()
        }
    }
}

private struct PermissionsSection: View {
    @ObservedObject var permissions: PermissionManager
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "Permissions") {
            SettingsCard(scheme: scheme) {
                PermissionRow(permission: .microphone, permissions: permissions, scheme: scheme)
                RowDivider(scheme: scheme)
                PermissionRow(permission: .accessibility, permissions: permissions, scheme: scheme)
            }
        }
        .onAppear { permissions.refresh() }
    }
}

private struct AboutSection: View {
    #if !DEBUG
    @ObservedObject private var updates = AppUpdates.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif
    @State private var showAcknowledgements = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SectionBlock(label: "About") {
            SettingsCard(scheme: scheme) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .frame(width: 48, height: 48)
                        .accessibilityLabel(appName)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Version \(appVersion)")
                            .font(.system(size: 12))
                            .foregroundColor(.textSecondary(for: scheme))
                        HStack(spacing: 8) {
                            Link("GitHub ↗", destination: URL(string: "https://github.com/ShishirAravindan/uttr")!)
                                .accessibilityLabel("Open the uttr repository on GitHub")
                            Button("Acknowledgements") { showAcknowledgements = true }
                                .help("Open-source projects uttr is built on")
                        }
                        .font(.system(size: 11))
                        .foregroundColor(.accentLink(for: scheme))
                        .buttonStyle(.plain)
                    }
                    #if !DEBUG
                    if updates.available {
                        Spacer(minLength: 0)
                        Button(action: updates.check) {
                            HStack(spacing: 5) {
                                ZStack {
                                    if updates.checking {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                    }
                                }
                                .frame(width: 14, height: 14)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: updates.checking)
                                Text(updates.checking ? "Checking…" : "Check for Updates…")
                            }
                        }
                        .controlSize(.small)
                        .disabled(!updates.canCheck)
                    }
                    #endif
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 18)
                .padding(.horizontal, 16)
                #if !DEBUG
                if updates.available {
                    RowDivider(scheme: scheme)
                    Toggle(isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatically check for updates")
                                .font(.system(size: 13))
                                .foregroundColor(.textPrimary(for: scheme))
                            Text("Check GitHub periodically. You choose when to download and install.")
                                .font(.system(size: 11))
                                .foregroundColor(.textTertiary(for: scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 16)
                }
                #endif
            }
        }
        .sheet(isPresented: $showAcknowledgements) { AcknowledgementsView() }
    }

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "uttr"
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }
}

private struct PermissionRow: View {
    let permission: PermissionType
    @ObservedObject var permissions: PermissionManager
    let scheme: ColorScheme

    private var status: PermissionManager.PermissionStatus { permissions.status(for: permission) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: status.icon)
                    .font(.system(size: 14))
                    .foregroundColor(Color(nsColor: status.color))
                    .help(status.displayText)
                    .accessibilityLabel("\(permission.displayName): \(status.displayText)")

                VStack(alignment: .leading, spacing: 2) {
                    Text(permission.displayName)
                        .font(.system(size: 13))
                        .foregroundColor(.textPrimary(for: scheme))
                    Text(permission.description)
                        .font(.system(size: 11))
                        .foregroundColor(.textTertiary(for: scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !status.isAuthorized {
                    Text(status.displayText)
                        .font(.system(size: 12))
                        .foregroundColor(.textSecondary(for: scheme))
                        .fixedSize()
                }

                SettingsActionButton(
                    icon: status.isAuthorized ? "gearshape" : "lock.open",
                    label: "\(permissions.primaryActionText(for: permission)) \(permission.displayName) permission",
                    scheme: scheme
                ) {
                    permissions.performPrimaryAction(for: permission)
                }
            }
            if permission == .accessibility && !status.isAuthorized {
                HStack(spacing: 8) {
                    Text("Enable \(permissions.applicationName) in System Settings. Use + to add it if missing.")
                        .font(.system(size: 11))
                        .foregroundColor(.textSecondary(for: scheme))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    SettingsActionButton(icon: "folder", label: "Show \(permissions.applicationName) in Finder", scheme: scheme) {
                        permissions.showApplicationInFinder()
                    }
                }
                .padding(.leading, 26)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
    }
}
