import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DeviceInfo: Identifiable, Hashable {
    let id: String // UDID
    let name: String
    let state: String
    var displayName: String { "\(name) · \(state)" }
}

final class PatcherViewModel: ObservableObject {
    @Published var appPath: String = ""
    @Published var appState: AppState = .empty
    @Published var identities: [String] = []
    @Published var selectedIdentity: String = ""
    @Published var entitlementsPath: String = ""
    @Published var devices: [DeviceInfo] = []
    @Published var selectedDeviceUDID: String = ""
    @Published var applyBinaryPatches: Bool = true
    @Published var isRunning: Bool = false
    @Published var logText: String = ""
    @Published var showLog: Bool = false
    @Published var resultState: ResultState = .idle

    enum AppState: Equatable {
        case empty
        case ready
        case rawMacOS
        case invalid(String)
    }

    enum ResultState: Equatable {
        case idle
        case success(String)
        case failure(String)
    }

    private let amber = Color(red: 1.0, green: 0.55, blue: 0.10)

    init() {
        refreshEnvironment()
    }

    var buttonTitle: String {
        if isRunning { return "Working…" }
        if selectedIdentity.isEmpty { return "Patch & Build Shims" }
        if selectedDeviceUDID.isEmpty { return "Patch, Build & Sign" }
        return "Patch, Sign & Install"
    }

    var canRun: Bool {
        !isRunning && appState == .ready
    }

    var convertCommand: String {
        let src = appPath.isEmpty ? "/path/to/Stray.app" : appPath
        return "python3 macos-on-ios-public/scripts/convert_app.py \"\(src)\" ./Stray-iOS.app com.example.strayios"
    }

    func validateApp(path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/$", with: "", options: .regularExpression)
        appPath = trimmed
        resultState = .idle
        let fm = FileManager.default
        guard !trimmed.isEmpty, fm.fileExists(atPath: trimmed) else {
            appState = .empty
            return
        }
        if fm.fileExists(atPath: trimmed + "/Stray-Mac-Shipping") {
            appState = .ready
        } else if fm.fileExists(atPath: trimmed + "/Contents/MacOS/Stray-Mac-Shipping") {
            appState = .rawMacOS
        } else {
            appState = .invalid("No Stray-Mac-Shipping found inside that folder.")
        }
    }

    func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = "Select your converted Stray.app"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.applicationBundle, .folder]
        if panel.runModal() == .OK, let url = panel.url {
            validateApp(path: url.path)
        }
    }

    func chooseEntitlements() {
        let panel = NSOpenPanel()
        panel.title = "Select entitlements.plist"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.propertyList]
        if panel.runModal() == .OK, let url = panel.url {
            entitlementsPath = url.path
        }
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func refreshEnvironment() {
        DispatchQueue.global(qos: .userInitiated).async {
            let foundIds = Self.detectSigningIdentities()
            let foundDevs = Self.detectConnectedDevices()
            DispatchQueue.main.async {
                self.identities = foundIds
                if self.selectedIdentity.isEmpty || (!foundIds.contains(self.selectedIdentity) && !self.selectedIdentity.isEmpty) {
                    self.selectedIdentity = foundIds.first ?? ""
                }
                self.devices = foundDevs
                if self.selectedDeviceUDID.isEmpty || !foundDevs.contains(where: { $0.id == self.selectedDeviceUDID }) {
                    self.selectedDeviceUDID = foundDevs.first?.id ?? ""
                }
            }
        }
    }

    private static func detectSigningIdentities() -> [String] {
        let out = runSync("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"])
        var results: [String] = []
        let pattern = try? NSRegularExpression(pattern: "\"([^\"]+)\"")
        for line in out.split(separator: "\n") {
            let s = String(line)
            if let m = pattern?.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
               let r = Range(m.range(at: 1), in: s) {
                let id = String(s[r])
                if !results.contains(id) { results.append(id) }
            }
        }
        return results
    }

    private static func detectConnectedDevices() -> [DeviceInfo] {
        let tmp = NSTemporaryDirectory() + "stray_devices_\(UUID().uuidString).json"
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        var env = ProcessInfo.processInfo.environment
        if env["DEVELOPER_DIR"] == nil && FileManager.default.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer") {
            env["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
        }
        _ = runSync("/usr/bin/xcrun", ["devicectl", "list", "devices", "--json-output", tmp], env: env)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: tmp)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let res = obj["result"] as? [String: Any],
              let list = res["devices"] as? [[String: Any]] else {
            return []
        }
        var out: [DeviceInfo] = []
        for item in list {
            let hw = item["hardwareProperties"] as? [String: Any] ?? [:]
            let dp = item["deviceProperties"] as? [String: Any] ?? [:]
            let cp = item["connectionProperties"] as? [String: Any] ?? [:]
            guard (hw["platform"] as? String) == "iOS",
                  let udid = hw["udid"] as? String, !udid.isEmpty else { continue }
            let name = (dp["name"] as? String) ?? "iPhone"
            let state = (cp["tunnelState"] as? String) ?? "paired"
            out.append(DeviceInfo(id: udid, name: name, state: state))
        }
        return out
    }

    private static func runSync(_ launchPath: String, _ args: [String], env: [String: String]? = nil) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = args
        if let env = env { proc.environment = env }
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    func locateScript() -> String? {
        if let resURL = Bundle.main.resourceURL {
            let embedded = resURL.appendingPathComponent("payload/scripts/install_stray_ios.sh").path
            if FileManager.default.fileExists(atPath: embedded) { return embedded }
        }
        let sibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("scripts/install_stray_ios.sh").path
        if FileManager.default.fileExists(atPath: sibling) { return sibling }
        return nil
    }

    func runPatch() {
        guard canRun else { return }
        guard let scriptPath = locateScript() else {
            resultState = .failure("Missing embedded scripts/install_stray_ios.sh.")
            return
        }

        isRunning = true
        showLog = true
        resultState = .idle
        logText = ""

        var args = [scriptPath, "--app", appPath]
        if applyBinaryPatches { args.append("--patch-binary") }
        if !selectedIdentity.isEmpty { args.append(contentsOf: ["--sign", selectedIdentity]) }
        if !entitlementsPath.isEmpty { args.append(contentsOf: ["--entitlements", entitlementsPath]) }
        if !selectedIdentity.isEmpty && !selectedDeviceUDID.isEmpty {
            args.append(contentsOf: ["--deploy", "--device", selectedDeviceUDID])
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = args
            var env = ProcessInfo.processInfo.environment
            if env["DEVELOPER_DIR"] == nil && FileManager.default.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer") {
                env["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
            }
            proc.environment = env

            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe

            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                DispatchQueue.main.async {
                    self.logText.append(chunk)
                }
            }

            do {
                try proc.run()
                proc.waitUntilExit()
                pipe.fileHandleForReading.readabilityHandler = nil
                let code = proc.terminationStatus
                DispatchQueue.main.async {
                    self.isRunning = false
                    if code == 0 {
                        let msg = !self.selectedDeviceUDID.isEmpty && !self.selectedIdentity.isEmpty
                            ? "Installed on your iPhone. Open Stray and tap the gear icon to tweak HUD & Frame Gen."
                            : "Done! Exit code 0."
                        self.resultState = .success(msg)
                    } else {
                        self.resultState = .failure("Exited with code \(code). Check the log below for details.")
                    }
                }
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.resultState = .failure(error.localizedDescription)
                }
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = PatcherViewModel()
    @State private var isDropTargeted = false

    private let bg = Color(red: 0.055, green: 0.067, blue: 0.088)
    private let card = Color(red: 0.095, green: 0.112, blue: 0.142)
    private let stroke = Color.white.opacity(0.08)
    private let amber = Color(red: 1.0, green: 0.54, blue: 0.10)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(alignment: .center, spacing: 10) {
                Circle()
                    .fill(amber)
                    .frame(width: 10, height: 10)
                    .shadow(color: amber.opacity(0.75), radius: 6)
                Text("stray on iOS")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                Spacer()
                Text("v1.0.2")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(amber)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(amber.opacity(0.14))
                    .clipShape(Capsule())
            }

            // 1. App Drop Card
            VStack(alignment: .leading, spacing: 8) {
                Text("CONVERTED STRAY.APP")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.white.opacity(0.45))

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        if vm.appPath.isEmpty {
                            Text("Drop Stray-iOS.app here")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundColor(.white.opacity(0.9))
                            Text("Or pick the converted iOS bundle from Finder.")
                                .font(.system(size: 11.5))
                                .foregroundColor(.white.opacity(0.45))
                        } else {
                            Text(URL(fileURLWithPath: vm.appPath).lastPathComponent)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text(vm.appPath)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.white.opacity(0.45))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer()
                    Button("Choose…") { vm.chooseApp() }
                        .buttonStyle(.bordered)
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(isDropTargeted ? amber.opacity(0.12) : card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(isDropTargeted ? amber : stroke, style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: vm.appPath.isEmpty ? [5, 4] : []))
                )
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    guard let p = providers.first else { return false }
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        if let u = url {
                            DispatchQueue.main.async { vm.validateApp(path: u.path) }
                        }
                    }
                    return true
                }

                // Inline validation hint
                switch vm.appState {
                case .empty:
                    EmptyView()
                case .ready:
                    Label("Ready — found Stray-Mac-Shipping at bundle root.", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundColor(.green.opacity(0.9))
                case .rawMacOS:
                    HStack(spacing: 8) {
                        Label("Raw macOS app — convert it first with macos-on-ios-public.", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(amber)
                        Spacer()
                        Button("Copy command") { vm.copyToClipboard(vm.convertCommand) }
                            .font(.system(size: 11))
                            .buttonStyle(.bordered)
                    }
                case .invalid(let msg):
                    Label(msg, systemImage: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundColor(.red.opacity(0.9))
                }
            }

            // 2. Signing & Device Card
            VStack(spacing: 12) {
                HStack {
                    Text("SIGNING CERT")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(.white.opacity(0.45))
                        .frame(width: 110, alignment: .leading)
                    Picker("", selection: $vm.selectedIdentity) {
                        Text("None (patch & compile only)").tag("")
                        ForEach(vm.identities, id: \.self) { id in
                            Text(id).tag(id)
                        }
                    }
                    .labelsHidden()
                }

                HStack {
                    Text("ENTITLEMENTS")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(.white.opacity(0.45))
                        .frame(width: 110, alignment: .leading)
                    Text(vm.entitlementsPath.isEmpty ? "Optional (increased-memory-limit recommended)" : URL(fileURLWithPath: vm.entitlementsPath).lastPathComponent)
                        .font(.system(size: 12))
                        .foregroundColor(vm.entitlementsPath.isEmpty ? .white.opacity(0.45) : .white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if !vm.entitlementsPath.isEmpty {
                        Button("Clear") { vm.entitlementsPath = "" }
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    Button("Choose…") { vm.chooseEntitlements() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                HStack {
                    Text("IPHONE")
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(.white.opacity(0.45))
                        .frame(width: 110, alignment: .leading)
                    Picker("", selection: $vm.selectedDeviceUDID) {
                        Text("Don't install now").tag("")
                        ForEach(vm.devices) { d in
                            Text(d.displayName).tag(d.id)
                        }
                    }
                    .labelsHidden()
                    Button(action: { vm.refreshEnvironment() }) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Refresh certificates and connected iPhones")
                }

                Divider().overlay(stroke)

                Toggle(isOn: $vm.applyBinaryPatches) {
                    Text("Apply verified binary patches (GFur 8 shells & bone limit)")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.85))
                }
                .toggleStyle(.checkbox)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(card))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(stroke, lineWidth: 1))

            // 3. Action bar
            HStack(spacing: 12) {
                Button(action: { vm.runPatch() }) {
                    HStack(spacing: 8) {
                        if vm.isRunning {
                            ProgressView().controlSize(.small).colorInvert()
                        }
                        Text(vm.buttonTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .foregroundColor(vm.canRun ? .black : .white.opacity(0.45))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(vm.canRun ? amber : Color.white.opacity(0.10))
                    )
                }
                .buttonStyle(.plain)
                .disabled(!vm.canRun)

                Button(vm.showLog ? "Hide Log" : "Show Log") {
                    vm.showLog.toggle()
                }
                .buttonStyle(.bordered)
            }

            if case .success(let msg) = vm.resultState {
                Label(msg, systemImage: "checkmark.seal.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.green)
            } else if case .failure(let msg) = vm.resultState {
                Label(msg, systemImage: "exclamationmark.octagon.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.red)
            }

            if vm.showLog {
                VStack(alignment: .trailing, spacing: 6) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            Text(vm.logText.isEmpty ? "Waiting for output…" : vm.logText)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.white.opacity(0.82))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .id("bottom")
                        }
                        .frame(height: 140)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.45)))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(stroke, lineWidth: 1))
                        .onChange(of: vm.logText) { _ in
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                    Button("Copy Log") { vm.copyToClipboard(vm.logText) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.55))
                }
            }

            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(width: 660)
        .background(bg)
        .preferredColorScheme(.dark)
    }
}

@main
struct StrayIOSPatcherApp: App {
    var body: some Scene {
        WindowGroup("Stray on iOS Patcher") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}
