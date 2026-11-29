import SwiftUI

// Menu bar front end for the tart-runner CLI. All logic lives in the CLI; this just polls and calls it.
let cli = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/tart-runner").path

struct Target: Decodable, Identifiable {
    let name: String, target: String, state: String, vm: String, labels: String
    let runners: Int, busy_count: Int
    var id: String { name }
    var running: Bool { state != "stopped" }
    var summary: String { running ? "\(state) (\(busy_count)/\(runners) busy)" : "\(state) (\(runners) runner\(runners == 1 ? "" : "s"))" }
}

@MainActor final class Model: ObservableObject {
    @Published var targets: [Target] = []
    @Published var error: String?
    @Published var working: Set<String> = []

    init() {
        refresh()
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in Task { @MainActor in self.refresh() } }
    }

    nonisolated static func run(_ args: [String]) -> (String, Int32) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: cli)
        p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return ("cannot run \(cli): \(error.localizedDescription)", -1) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), p.terminationStatus)
    }

    func refresh() {
        Task.detached {
            let (out, code) = Model.run(["status", "--json"])
            let t = try? JSONDecoder().decode([Target].self, from: Data(out.utf8))
            await MainActor.run {
                if let t { self.targets = t }
                self.error = (code == 0 && t != nil) ? nil : out.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    func act(_ key: String, _ args: [String]) {
        working.insert(key)
        Task.detached {
            _ = Model.run(args)
            await MainActor.run { self.working.remove(key); self.refresh() }
        }
    }

    func toggle(_ t: Target) { act(t.name, [t.running ? "stop" : "start", t.name]) }

    var icon: String {
        let states = Set(targets.map(\.state))
        if error != nil && targets.isEmpty { return "exclamationmark.triangle" }
        if states.contains("busy") { return "bolt.circle.fill" }
        if states.contains("idle") { return "bolt.horizontal.circle.fill" }
        if states.contains("starting") || states.contains("draining") { return "hourglass.circle" }
        return "bolt.slash.circle"
    }
}

@main struct TartRunnerApp: App {
    @StateObject private var model = Model()

    var body: some Scene {
        MenuBarExtra {
            ForEach(model.targets) { t in
                Toggle("\(t.name): \(t.summary)\(model.working.contains(t.name) ? " …" : "")",
                       isOn: Binding(get: { t.running }, set: { _ in model.toggle(t) }))
                    .disabled(model.working.contains(t.name) || t.state == "draining")
                // Renders as a submenu; a running org picks up the new count within a few seconds.
                Picker("    Runners", selection: Binding(get: { t.runners },
                                                         set: { model.act(t.name, ["scale", t.name, String($0)]) })) {
                    ForEach(Array(Set(1...6).union([t.runners])).sorted(), id: \.self) { n in
                        Text("\(n) runner\(n == 1 ? "" : "s")").tag(n)
                    }
                }
                .disabled(model.working.contains(t.name))
                if t.state == "draining" || t.state == "busy" {
                    Button("    Force stop \(t.name) (fails running jobs)") { model.act(t.name, ["stop", t.name, "--now"]) }
                }
                Divider()
            }
            if let e = model.error { Text(e).lineLimit(3) }
            Divider()
            Button("Start all") { model.act("all", ["start"]) }
                .disabled(!model.targets.contains(where: { !$0.running }))
            Button("Stop all now") { model.act("all", ["stop", "--now"]) }
                .disabled(!model.targets.contains(where: \.running))
            Button("Refresh") { model.refresh() }
            Button("Open Log") {
                NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Logs/tart-runner.log"))
            }
            Button("Quit") { NSApplication.shared.terminate(nil) }
        } label: {
            Image(systemName: model.icon)
        }
    }
}
