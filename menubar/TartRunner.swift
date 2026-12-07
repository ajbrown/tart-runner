import SwiftUI

// Menu bar front end for the tart-runner CLI. All logic lives in the CLI; this just polls and calls it.
// The CLI ships inside the app (Contents/Resources/bin); a source checkout's ~/.local/bin link is the fallback.
let home = FileManager.default.homeDirectoryForCurrentUser
let cli = Bundle.main.url(forResource: "tart-runner", withExtension: nil, subdirectory: "bin")?.path
    ?? home.appendingPathComponent(".local/bin/tart-runner").path
let mcpServer = Bundle.main.url(forResource: "server", withExtension: "py", subdirectory: "mcp")?.path

func runCLI(_ args: [String], onOutput: ((String) -> Void)? = nil) -> (String, Int32) {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: cli)
    p.arguments = args
    p.standardOutput = pipe; p.standardError = pipe
    var collected = Data()
    let lock = NSLock()
    pipe.fileHandleForReading.readabilityHandler = { h in
        let d = h.availableData
        guard !d.isEmpty else { return }
        lock.lock(); collected.append(d); lock.unlock()
        onOutput?(String(decoding: d, as: UTF8.self))
    }
    do { try p.run() } catch { return ("cannot run \(cli): \(error.localizedDescription)", -1) }
    p.waitUntilExit()
    pipe.fileHandleForReading.readabilityHandler = nil
    lock.lock(); collected.append(pipe.fileHandleForReading.readDataToEndOfFile()); lock.unlock()
    return (String(decoding: collected, as: UTF8.self), p.terminationStatus)
}

struct Job: Decodable {
    let name: String, status: String, started: Double
    let repo: String?, workflow: String?, ref: String?, url: String?
    var elapsed: String {
        let s = max(0, Int(Date().timeIntervalSince1970 - started))
        return s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m" : "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

struct RunnerVM: Decodable, Identifiable {
    let vm: String, state: String, cpu: Double, mem_mb: Int, disk_added_gb: Int
    let job: Job?
    var id: String { vm }
    var usage: String { String(format: "CPU %.0f%% · %.1f GB RAM · +%d GB disk", cpu, Double(mem_mb) / 1024, disk_added_gb) }
}

struct Resources: Decodable {
    struct Disk: Decodable { let base: Int, jobs: Int, image_cache: Int }
    struct Host: Decodable { let cpus: Int, mem_mb: Int }
    let vms: Int, cpu: Double, mem_mb: Int, disk_gb: Disk, host: Host
    var summary: String {
        // cpu is ps-style: 100 = one core busy
        String(format: "This Mac: %d VM%@ · %.1f of %d cores · %.0f of %d GB RAM · %d GB disk",
               vms, vms == 1 ? "" : "s", cpu / 100, host.cpus, Double(mem_mb) / 1024, host.mem_mb / 1024,
               disk_gb.base + disk_gb.jobs + disk_gb.image_cache)
    }
}

struct Stats: Decodable {
    struct Period: Decodable {
        let jobs: Int, passed: Int, failed: Int, other: Int, secs: Int, value: Double
    }
    let today: Period, week: Period, month: Period, all: Period
}

/// Opens Terminal running a tart-runner command (for interactive or streaming commands).
func runInTerminal(_ name: String, _ args: [String]) {
    let q: (String) -> String = { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    let script = FileManager.default.temporaryDirectory.appendingPathComponent("tart-runner-\(name).command")
    let body = "#!/bin/bash\n" + ([cli] + args).map(q).joined(separator: " ") + "\n"
    try? body.write(to: script, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    NSWorkspace.shared.open(script)
}

/// A runner slot that keeps failing to start, and why (low disk, VM won't boot, can't reach GitHub…).
struct Trouble: Decodable { let runner: Int, since: Double, reason: String }

struct Target: Decodable, Identifiable {
    let name: String, target: String, state: String, vm: String, labels: String
    let runners: Int, busy_count: Int
    let vms: [RunnerVM]
    let trouble: [Trouble]?   // optional: older CLIs don't report it
    var id: String { name }
    var running: Bool { state != "stopped" }
    var troubled: Bool { running && !(trouble ?? []).isEmpty }
    /// One line per distinct reason, e.g. "Can't start 4 runners: only 20 GB disk free, needs 30 · 2h"
    var troubleLines: [String] {
        Dictionary(grouping: trouble ?? [], by: \.reason).sorted { $0.key < $1.key }.map { reason, ts in
            let mins = Int(Date().timeIntervalSince1970 - (ts.map(\.since).min() ?? 0)) / 60
            let age = mins < 60 ? "\(mins)m" : "\(mins / 60)h \(mins % 60)m"
            return "Can't start \(ts.count) runner\(ts.count == 1 ? "" : "s"): \(reason) · \(age)"
        }
    }
    var summary: String { running ? "\(state) (\(busy_count)/\(runners) busy)" : "\(state) (\(runners) runner\(runners == 1 ? "" : "s"))" }
}

@MainActor final class Model: ObservableObject {
    @Published var targets: [Target] = []
    @Published var resources: Resources?
    @Published var stats: Stats?
    @Published var error: String?
    @Published var working: Set<String> = []

    // Each refresh calls GitHub once per org: every 10s while the panel is open, every 60s for the icon otherwise.
    var panelOpen = false { didSet { if panelOpen { refresh() } } }
    private var lastRefresh = Date.distantPast

    init() {
        refresh()
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            Task { @MainActor in
                if self.panelOpen || Date().timeIntervalSince(self.lastRefresh) >= 59 { self.refresh() }
                if Date().timeIntervalSince(self.lastUpdateCheck) >= 86400 { await self.checkForUpdate() }
            }
        }
    }

    // Once a day, ask GitHub for the latest release. Only release builds (plain x.y.z) check; dev builds never nag.
    @Published var update: String?
    private var lastUpdateCheck = Date.distantPast
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    func checkForUpdate() async {
        lastUpdateCheck = Date()
        guard Model.version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://api.github.com/repos/ajbrown/tart-runner/releases/latest"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let tag = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["tag_name"] as? String
        else { return }
        let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        update = latest.compare(Model.version, options: .numeric) == .orderedDescending ? latest : nil
    }

    /// Homebrew installs upgrade in Terminal and relaunch; others get the release page.
    func installUpdate() {
        guard FileManager.default.fileExists(atPath: "/opt/homebrew/Caskroom/tart-runner") else {
            NSWorkspace.shared.open(URL(string: "https://github.com/ajbrown/tart-runner/releases/latest")!); return
        }
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("tart-runner-update.command")
        try? """
        #!/bin/bash
        /opt/homebrew/bin/brew upgrade --cask ajbrown/tap/tart-runner && { pkill -x TartRunner; sleep 1; open -a TartRunner; }
        """.write(to: script, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        NSWorkspace.shared.open(script)
    }

    func refresh() { lastRefresh = Date(); Task { await reload() } }

    /// Fetches status, resources and stats; awaitable so actions can hold their spinner until the UI is current.
    func reload() async {
        await Task.detached {
            let (out, code) = runCLI(["status", "--json"])
            let t = try? JSONDecoder().decode([Target].self, from: Data(out.utf8))
            let r = try? JSONDecoder().decode(Resources.self, from: Data(runCLI(["resources"]).0.utf8))
            let st = try? JSONDecoder().decode(Stats.self, from: Data(runCLI(["stats", "--json"]).0.utf8))
            await MainActor.run {
                self.stats = st
                self.targets = t ?? []
                self.resources = r
                self.error = (code == 0 && t != nil) ? nil : out.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }.value
    }

    /// Runs a CLI action; `working` (which shows a spinner) stays set until the refreshed status is on screen.
    func act(_ key: String, _ args: [String], then: (() -> Void)? = nil) {
        working.insert(key)
        Task {
            _ = await Task.detached { runCLI(args) }.value
            await reload()
            working.remove(key)
            then?()
        }
    }

    // Runner count: shown instantly, sent once clicks pause, so + + + is one change to 3 more.
    @Published var pendingRunners: [String: Int] = [:]
    private var scaleTasks: [String: Task<Void, Never>] = [:]

    func runners(_ t: Target) -> Int { pendingRunners[t.name] ?? t.runners }

    func scale(_ t: Target, by delta: Int) {
        let n = min(99, max(1, runners(t) + delta))
        pendingRunners[t.name] = n
        scaleTasks[t.name]?.cancel()
        scaleTasks[t.name] = Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            act(t.name, ["scale", t.name, String(n)]) {
                // keep showing the new number unless another click changed it meanwhile
                if self.pendingRunners[t.name] == n { self.pendingRunners[t.name] = nil }
            }
        }
    }

    func toggle(_ t: Target) { act(t.name, [t.running ? "stop" : "start", t.name]) }

    var icon: String {
        let states = Set(targets.map(\.state))
        if error != nil && targets.isEmpty { return "exclamationmark.triangle" }
        if targets.contains(where: \.troubled) { return "exclamationmark.triangle.fill" }   // outranks busy: someone should look
        if states.contains("busy") { return "bolt.circle.fill" }
        if states.contains("idle") { return "bolt.horizontal.circle.fill" }
        if states.contains("starting") || states.contains("draining") { return "hourglass.circle" }
        return "bolt.slash.circle"
    }
}

// MARK: - Setup

struct Check: Decodable, Identifiable {
    let id: String, ok: Bool, required: Bool, title: String, detail: String
}

@MainActor final class Setup: ObservableObject {
    @Published var checks: [Check] = []
    @Published var log = ""
    @Published var busy: String?
    @Published var orgs = ""

    // The LaunchAgents point at this bundle's CLI, so the app must live somewhere stable.
    var appPath: String { Bundle.main.bundlePath }
    var appLocationOK: Bool {
        !appPath.contains("/AppTranslocation/")
            && (appPath.hasPrefix("/Applications/") || appPath.hasPrefix(home.appendingPathComponent("Applications").path + "/"))
    }
    var requiredOK: Bool { appLocationOK && !checks.isEmpty && checks.allSatisfy { $0.ok || !$0.required } }
    func check(_ id: String) -> Check? { checks.first { $0.id == id } }
    var toolsMissing: Bool { ["tart", "gh", "jq"].contains { check($0)?.ok == false } }

    func refresh() {
        Task.detached {
            let (out, _) = runCLI(["doctor", "--json"])
            let c = (try? JSONDecoder().decode([Check].self, from: Data(out.utf8))) ?? []
            await MainActor.run {
                self.checks = c
                if self.orgs.isEmpty, let cfg = c.first(where: { $0.id == "config" }), cfg.ok { self.orgs = cfg.detail }
            }
        }
    }

    /// Runs a CLI command, streaming its output into the log, then re-checks.
    func run(_ label: String, _ args: [String]) {
        busy = label
        log += "$ tart-runner \(args.joined(separator: " "))\n"
        Task.detached {
            let (_, code) = runCLI(args) { chunk in Task { @MainActor in self.log += chunk } }
            await MainActor.run {
                self.log += code == 0 ? "\n" : "(exit \(code))\n\n"
                self.busy = nil
                self.refresh()
            }
        }
    }

    func saveOrgs() {
        let targets = orgs.split(whereSeparator: { $0 == " " || $0 == "," }).map { t -> String in
            let s = String(t); return s.contains(":") ? s : "org:\(s)"   // a bare name means an org
        }
        guard !targets.isEmpty else { return }
        run("Saving orgs", ["init"] + targets)
    }

    /// gh's browser sign-in is interactive, so it runs in Terminal.
    func signIn() {
        runInTerminal("github-login", ["gh-login"])
        log += "Opened Terminal for GitHub sign-in. Click Re-check when it's done.\n"
    }

    func moveToApplications() {
        let dest = URL(fileURLWithPath: "/Applications/TartRunner.app")
        busy = "Moving"
        Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = [Bundle.main.bundlePath, dest.path]
            try? p.run(); p.waitUntilExit()
            await MainActor.run {
                self.busy = nil
                if p.terminationStatus == 0 {
                    NSWorkspace.shared.openApplication(at: dest, configuration: .init()) { _, _ in
                        DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
                    }
                } else {
                    self.log += "Could not copy to /Applications. Drag Tart Runner there in Finder, then open it from there.\n"
                }
            }
        }
    }
}

struct CheckRow<Action: View>: View {
    let ok: Bool, required: Bool, title: String, detail: String
    @ViewBuilder let action: () -> Action
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : (required ? "xmark.circle.fill" : "minus.circle"))
                .foregroundStyle(ok ? .green : (required ? .red : .secondary))
                .accessibilityLabel(ok ? "Done" : (required ? "Needs attention" : "Optional"))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2)
            }
            Spacer()
            if !ok { action() }
        }
    }
}

struct SetupView: View {
    @StateObject private var s = Setup()
    @Environment(\.dismiss) private var dismiss
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Set up Tart Runner").font(.title2).bold()
            Text("Runs GitHub Actions jobs on this Mac in throwaway Tart VMs. Fix each item below; anything missing can be installed from here.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    CheckRow(ok: s.appLocationOK, required: true, title: "App location",
                             detail: s.appLocationOK ? s.appPath : "Run Tart Runner from Applications so its background runners keep working.") {
                        Button("Move to Applications") { s.moveToApplications() }
                    }
                    if let host = s.check("host") {
                        CheckRow(ok: host.ok, required: true, title: host.title, detail: host.detail) { EmptyView() }
                    }
                    let tools = ["tart", "gh", "jq"].compactMap { s.check($0) }
                    CheckRow(ok: !s.toolsMissing && !tools.isEmpty, required: true, title: "Tart, GitHub CLI and jq",
                             detail: tools.map { "\($0.title): \($0.ok ? "installed" : "missing")" }.joined(separator: " · ")) {
                        Button("Install") { s.run("Installing tools", ["install-deps"]) }
                    }
                    if let auth = s.check("gh_auth") {
                        CheckRow(ok: auth.ok, required: true, title: auth.title, detail: auth.detail) {
                            Button("Sign In…") { s.signIn() }.disabled(s.check("gh")?.ok != true)
                        }
                    }
                    if let cfg = s.check("config") {
                        VStack(alignment: .leading, spacing: 6) {
                            CheckRow(ok: cfg.ok, required: true, title: "GitHub orgs to serve", detail: cfg.detail) { EmptyView() }
                            HStack {
                                TextField("my-org, other-org, repo:owner/name", text: $s.orgs)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityLabel("GitHub orgs to serve")
                                Button("Save") { s.saveOrgs() }.disabled(s.orgs.trimmingCharacters(in: .whitespaces).isEmpty)
                            }.padding(.leading, 28)
                        }
                    }
                    if let r = s.check("rosetta") {
                        CheckRow(ok: r.ok, required: false, title: r.title, detail: r.ok ? r.detail : "Optional: lets jobs run x86-64 tools and containers.") {
                            Button("Install") { s.run("Installing Rosetta", ["install-rosetta"]) }
                        }
                    }
                    if let l = s.check("cli_link") {
                        CheckRow(ok: l.ok, required: false, title: l.title, detail: l.ok ? l.detail : "Optional: use tart-runner from a terminal.") {
                            Button("Add") { s.run("Linking", ["link"]) }
                        }
                    }
                }.padding(6)
            }

            if let server = mcpServer {
                let cmd = "claude mcp add --scope user tart-runner -- /usr/bin/python3 '\(server)'"
                VStack(alignment: .leading, spacing: 4) {
                    Text("Optional: let AI agents control the runners (MCP)").fontWeight(.medium)
                    HStack {
                        Text(cmd).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(2)
                        Spacer()
                        Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(cmd, forType: .string) }
                    }
                }
            }

            if !s.log.isEmpty || s.busy != nil {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(s.log).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).id("end")
                    }
                    .frame(height: 120).padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .onChange(of: s.log) { _ in proxy.scrollTo("end", anchor: .bottom) }
                }
            }

            HStack {
                if let b = s.busy { ProgressView().controlSize(.small); Text("\(b)…").foregroundStyle(.secondary) }
                Spacer()
                Button("Re-check") { s.refresh() }.disabled(s.busy != nil)
                Button("Done") { onDone(); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!s.requiredOK || s.busy != nil)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { s.refresh() }
    }
}

// MARK: - App

@main struct TartRunnerApp: App {
    @StateObject private var model = Model()

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model)
                .onAppear { model.panelOpen = true }
                .onDisappear { model.panelOpen = false }
        } label: {
            MenuLabel(icon: model.icon)
        }
        .menuBarExtraStyle(.window)   // a custom panel instead of a native menu, so it can carry the brand
        Window("Set Up Tart Runner", id: "setup") {
            SetupView(onDone: { model.refresh() })
                .tint(Brand.gold)
                .background(Brand.night)
                .environment(\.colorScheme, .dark)
        }
        .windowResizability(.contentSize)
    }
}

struct MenuLabel: View {
    let icon: String
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Image(systemName: icon)
            .task {   // first launch, or anything required missing: open setup
                let (out, _) = await Task.detached { runCLI(["doctor", "--json"]) }.value
                let checks = (try? JSONDecoder().decode([Check].self, from: Data(out.utf8))) ?? []
                let inApps = Bundle.main.bundlePath.hasPrefix("/Applications/")
                    || Bundle.main.bundlePath.hasPrefix(home.appendingPathComponent("Applications").path + "/")
                if !inApps || checks.isEmpty || checks.contains(where: { $0.required && !$0.ok }) {
                    openWindow(id: "setup"); NSApp.activate(ignoringOtherApps: true)
                }
            }
    }
}

// MARK: - Panel (Bluminal Labs brand: indigo night; gold = this Mac; blue = links)

enum Brand {
    static let night = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x29 / 255)
    static let deep = Color(red: 0x11 / 255, green: 0x14 / 255, blue: 0x22 / 255)
    static let surface = Color(red: 0x1a / 255, green: 0x1e / 255, blue: 0x33 / 255)
    static let line = Color(red: 0x2d / 255, green: 0x31 / 255, blue: 0x43 / 255)
    static let ink = Color(red: 0xf4 / 255, green: 0xf3 / 255, blue: 0xf0 / 255)
    static let mute = Color(red: 0x9a / 255, green: 0x9e / 255, blue: 0xb0 / 255)
    static let blue = Color(red: 0x8d / 255, green: 0xb0 / 255, blue: 0xfa / 255)   // link blue, readable on night
    static let gold = Color(red: 0xe6 / 255, green: 0xac / 255, blue: 0x37 / 255)
    // The brand's bloom lettermark (bundled SVG; NSImage reads SVG on macOS 14+, so it's optional)
    static let mark: NSImage? = Bundle.main.url(forResource: "lettermark", withExtension: "svg").flatMap(NSImage.init(contentsOf:))
}

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct PanelView: View {
    @ObservedObject var model: Model
    @Environment(\.openWindow) private var openWindow
    // A ScrollView has no natural height in a menu bar panel and collapses to zero,
    // so measure the org list and size the scroll area to it (scrolling only past the cap).
    @State private var listHeight: CGFloat = 120

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(16)
            Rectangle().fill(Brand.line).frame(height: 1)
            if let st = model.stats { stats(st).padding(16); Rectangle().fill(Brand.line).frame(height: 1) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if model.targets.isEmpty {
                        Text(model.error ?? "No orgs yet. Open Set Up to choose which orgs to serve.")
                            .foregroundStyle(Brand.mute).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(model.targets) { orgRow($0) }
                }
                .padding(16)
                .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
            }
            .frame(height: min(listHeight, 460))
            .onPreferenceChange(HeightKey.self) { listHeight = $0 }
            Rectangle().fill(Brand.line).frame(height: 1)
            footer.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .frame(width: 380)
        .background(Brand.night)
        .foregroundStyle(Brand.ink)
        .tint(Brand.gold)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if let mark = Brand.mark { Image(nsImage: mark).resizable().frame(width: 26, height: 26).accessibilityHidden(true) }
                Text("Tart Runner").font(.system(size: 15, weight: .bold))
                Spacer()
                Button("Set Up…") { openWindow(id: "setup"); NSApp.activate(ignoringOtherApps: true) }
                    .buttonStyle(.plain).foregroundStyle(Brand.blue)
            }
            if let r = model.resources, r.vms > 0 {
                Text(r.summary).font(.caption).foregroundStyle(Brand.mute)
            }
            if let v = model.update {
                Button("Update available: \(Model.version) to \(v)") { model.installUpdate() }
                    .buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(Brand.gold)
            }
        }
    }

    /// The one bold element: jobs run, and what those minutes would have cost on GitHub-hosted runners.
    private func stats(_ st: Stats) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 0) {
                period("Today", st.today); period("This week", st.week)
                period("This month", st.month); period("All time", st.all)
            }
            HStack {
                Text("Jobs run, and their value as GitHub-hosted minutes").font(.caption2).foregroundStyle(Brand.mute)
                Spacer()
                Button("Full report") { runInTerminal("stats", ["stats"]) }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Brand.blue)
            }
        }
    }

    private func period(_ label: String, _ p: Stats.Period) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Brand.mute)
            Text("\(p.jobs)").font(.system(size: 20, weight: .bold)).monospacedDigit()
            Text(String(format: "$%.2f", p.value)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Brand.gold)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(p.jobs) jobs, worth \(String(format: "$%.2f", p.value))")
    }

    private func orgRow(_ t: Target) -> some View {
        let busyWorking = model.working.contains(t.name)
        let pending = busyWorking || model.pendingRunners[t.name] != nil
        let count = model.runners(t)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.name).font(.system(size: 13, weight: .semibold))
                    Text(t.running ? "\(t.state), \(t.busy_count) of \(count) busy" : "off, \(count) runner\(count == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(Brand.mute)
                }
                Spacer()
                if pending {   // input received; waiting for the org to report back
                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                        .accessibilityLabel("Updating \(t.name)")
                }
                HStack(spacing: 0) {   // runner count; a running org applies it within seconds
                    stepButton("minus", "Fewer runners for \(t.name)", disabled: count <= 1) { model.scale(t, by: -1) }
                    Text("\(count)").font(.system(size: 12, weight: .semibold)).monospacedDigit().frame(minWidth: 18)
                        .foregroundStyle(model.pendingRunners[t.name] != nil ? Brand.gold : Brand.ink)
                    stepButton("plus", "More runners for \(t.name)", disabled: count >= 99) { model.scale(t, by: 1) }
                }
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 6).stroke(Brand.line))
                Toggle("", isOn: Binding(get: { t.running }, set: { _ in model.toggle(t) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .disabled(busyWorking || t.state == "draining")
                    .accessibilityLabel("Run \(t.name)")
            }
            if t.troubled {
                ForEach(t.troubleLines, id: \.self) { line in
                    Label(line, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(t.vms) { runnerRow($0) }
            if t.state == "busy" || t.state == "draining" {
                Button("Force stop (fails running jobs)") { model.act(t.name, ["stop", t.name, "--now"]) }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Brand.mute)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Brand.surface))
    }

    private func stepButton(_ icon: String, _ label: String, disabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18) }
            .buttonStyle(.plain).foregroundStyle(disabled ? Brand.line : Brand.ink).disabled(disabled)
            .accessibilityLabel(label)
    }

    private func runnerRow(_ v: RunnerVM) -> some View {
        HStack(spacing: 8) {
            Circle().fill(v.job != nil ? Brand.gold : .clear).overlay(Circle().stroke(v.job != nil ? Brand.gold : Brand.mute, lineWidth: 1.5))
                .frame(width: 8, height: 8).accessibilityHidden(true)
            if let job = v.job {
                VStack(alignment: .leading, spacing: 1) {
                    Text(job.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text([job.repo, job.elapsed, String(format: "%.1f GB", Double(v.mem_mb) / 1024)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(Brand.mute).lineLimit(1)
                }
                .help([job.workflow, job.ref, v.usage].compactMap { $0 }.joined(separator: "\n"))
                Spacer()
                if let u = job.url, let url = URL(string: u) {
                    iconButton("arrow.up.right.square", "Open \(job.name) on GitHub") { NSWorkspace.shared.open(url) }
                }
                iconButton("text.alignleft", "Show live log for \(job.name)") { runInTerminal("log-\(v.vm)", ["job-log", v.vm]) }
            } else {
                Text("\(v.state) runner").font(.caption).foregroundStyle(Brand.mute)
                Spacer()
                Text(v.usage).font(.caption2).foregroundStyle(Brand.mute).lineLimit(1)
            }
        }
        .padding(.leading, 2)
    }

    private func iconButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 12)) }
            .buttonStyle(.plain).foregroundStyle(Brand.blue).help(label).accessibilityLabel(label)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button("Start all") { model.act("all", ["start"]) }
                .disabled(!model.targets.contains(where: { !$0.running }))
            Button("Stop all now") { model.act("all", ["stop", "--now"]) }
                .disabled(!model.targets.contains(where: \.running))
            Spacer()
            Button("Open Log") { NSWorkspace.shared.open(home.appendingPathComponent("Library/Logs/tart-runner.log")) }
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
        .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.blue)
    }
}
