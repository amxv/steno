import AppKit
import StenoCore
import SwiftUI

/// The Claude Console credit balance at the top of the Usage tab, with its grants.
struct ConsoleCreditsSection: View {
    @ObservedObject var app: AppModel
    @ObservedObject var monitor: ConsoleCreditsMonitor
    @State private var connecting = false
    @State private var message = ""
    /// Grants listed before the rest are summarized.
    static let shownGrants = 24

    var body: some View {
        let state = monitor.state
        TimelineView(.periodic(from: .now, by: 60)) { context in
            balance(state, now: context.date)
        }
        if let credits = state.credits, !credits.grants.isEmpty {
            grants(credits, now: .now)
        }
        controls(state)
            .sheet(isPresented: $connecting) { ConsoleConnectSheet(monitor: monitor) }
    }

    private func balance(_ state: ConsoleCreditsState, now: Date) -> some View {
        Section {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude Console API credits").foregroundStyle(.secondary)
                    if let credits = state.credits {
                        Text(credits.format(credits.balanceMinor))
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(state.isStale(now: now) ? .secondary : .primary)
                            .contentTransition(.numericText())
                            .textSelection(.enabled)
                    } else {
                        Text(state.error == nil ? "Checking…" : "Unavailable")
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    if let name = state.credits?.organizationName {
                        Text(name).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if state.refreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Button { monitor.refresh(.manual) } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .help("Refresh Claude credits")
                        .accessibilityLabel("Refresh Claude credits")
                }
            }
            .padding(.vertical, 4)
            status(state, now: now)
            if state.organizations.count > 1, let shown = state.credits {
                Picker("Organization", selection: Binding(
                    get: { shown.organizationID },
                    set: { id in
                        do { try app.save { $0.creditsOrganizationID = id } } catch { message = error.localizedDescription }
                        monitor.select(id)
                    })) {
                    ForEach(state.organizations) { organization in
                        Text("\(organization.organizationName ?? "Unnamed organization") (\(organization.format(organization.balanceMinor)))")
                            .tag(organization.organizationID)
                    }
                }
            }
            if let credits = state.credits {
                LabeledContent("Spent this month (UTC)") {
                    if let spend = credits.monthToDateSpendMinor {
                        Text(credits.format(spend)).monospacedDigit()
                    } else {
                        Text("Unavailable").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private func status(_ state: ConsoleCreditsState, now: Date) -> some View {
        if let error = state.error {
            HStack(alignment: .firstTextBaseline) {
                SettingsMessage(state.credits.map {
                    "\(error.localizedDescription) Balance last read \(ConsoleCreditsState.age(of: $0.fetchedAt, now: now))."
                } ?? error.localizedDescription)
                .fixedSize(horizontal: false, vertical: true)
                if error.needsNewSession {
                    Spacer()
                    Button("Reconnect…") { connecting = true }
                }
            }
        } else if let credits = state.credits {
            HStack {
                Text("Updated \(ConsoleCreditsState.age(of: credits.fetchedAt, now: now))")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private func grants(_ credits: ConsoleCredits, now: Date) -> some View {
        Section {
            ForEach(credits.grants.prefix(Self.shownGrants)) { grant in
                ConsoleGrantRow(grant: grant, credits: credits, now: now)
            }
            if credits.grants.count > Self.shownGrants {
                let more = credits.grants.count - Self.shownGrants
                Text("And \(more) more grant\(more == 1 ? "" : "s"), included in the total.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        } header: {
            Text("Credit grants")
        } footer: {
            Text("Soonest expiry first. Grants expire at midnight UTC. The remaining total is the balance the Console reports, which can differ from the sum of these grants.")
                .settingsFooter()
        }
    }

    private func controls(_ state: ConsoleCreditsState) -> some View {
        Section {
            Toggle("Show balance in menu bar", isOn: Binding(
                get: { app.settings.showCreditsInMenuBar },
                set: { value in
                    do { try app.save { $0.showCreditsInMenuBar = value } }
                    catch { message = error.localizedDescription }
                }))
            HStack {
                Button("Open Billing Page") { NSWorkspace.shared.open(ConsoleCreditsClient.billingPage) }
                Spacer()
                Button("Replace Session…") { connecting = true }
                Button("Disconnect", role: .destructive) {
                    Task {
                        do { try await monitor.disconnect(); message = "" }
                        catch { message = error.localizedDescription }
                    }
                }
            }
            if !message.isEmpty { SettingsMessage(message) }
        } footer: {
            Text("steno reads the balance from the Claude Console billing page with your browser session, at most every 30 minutes and when you open this pane or the menu. The session key is kept in your login Keychain.")
                .settingsFooter()
        }
    }
}

/// One grant: its name and kind, a bar of what is left, and its expiry.
private struct ConsoleGrantRow: View {
    let grant: ConsoleCredits.Grant
    let credits: ConsoleCredits
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(grant.title).lineLimit(1)
                Text(kind).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary.opacity(0.6), in: Capsule())
                Spacer()
                Text("\(credits.format(grant.remainingMinor)) of \(credits.format(grant.grantedMinor)) left")
                    .monospacedDigit()
            }
            ProgressView(value: 1 - grant.usedFraction)
                .tint(grant.remainingMinor > 0 ? Color.accentColor : .secondary)
            HStack {
                Text(grant.expiresAt.map { "Expires \(ConsoleCredits.expiryText($0, now: now))" } ?? "No expiry reported")
                if !grant.products.isEmpty {
                    Text("Applies to \(grant.products.formatted(.list(type: .and)))")
                }
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var kind: String {
        if grant.program == ConsoleCredits.subscriptionProgram { return "Subscription" }
        return grant.kind == .purchased ? "Purchased" : "Promotional"
    }
}

/// The Usage tab's invitation to connect, shown until a session is saved.
struct ConsoleCreditsConnectRow: View {
    @ObservedObject var monitor: ConsoleCreditsMonitor
    @State private var connecting = false

    var body: some View {
        Section {
            HStack(alignment: .center, spacing: 12) {
                Text("Show the prepaid API credits left in your Claude Console organization here and in the menu bar.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Connect…") { connecting = true }
            }
        } header: {
            Text("Claude Console credits")
        } footer: {
            Text("Optional. This is your API credit balance, not a Claude subscription's chat or Claude Code limits.")
                .settingsFooter()
        }
        .sheet(isPresented: $connecting) { ConsoleConnectSheet(monitor: monitor) }
    }
}

/// Takes a sessionKey cookie, checks it against the Console and saves it to the Keychain.
struct ConsoleConnectSheet: View {
    @ObservedObject var monitor: ConsoleCreditsMonitor
    @Environment(\.dismiss) private var dismiss
    @State private var session = ""
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Sign in at platform.claude.com in your browser.")
                        Text("2. Open the browser's developer tools, then Application (Chrome) or Storage (Safari, Firefox), then Cookies for platform.claude.com.")
                        Text("3. Copy the value of the sessionKey cookie and paste it below.")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    SecureField("Session key", text: $session, prompt: Text("sk-ant-sid…"))
                        .onSubmit { Task { await connect() } }
                } header: {
                    Text("Connect Claude Console").font(.headline)
                } footer: {
                    Text("steno checks the session, then saves it in your login Keychain. It only reads billing data and sends the key only to platform.claude.com. The key opens your Claude account, so keep it private. Signing out of the Console ends the session.")
                        .settingsFooter()
                }
                if !message.isEmpty { SettingsMessage(message) }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            Divider()
            HStack {
                Button("Open Console") { NSWorkspace.shared.open(ConsoleCreditsClient.billingPage) }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect") { Task { await connect() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
        }
        .disabled(busy)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func connect() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await monitor.connect(session)
            session = ""
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}
