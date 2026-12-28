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
    @Published var isSpanish: Bool = {
        let lang = Locale.preferredLanguages.first ?? "en"
        return lang.lowercased().hasPrefix("es")
    }()
    @Published var appPath: String = ""
    @Published var bundleID: String = "com.strayonios.game"
    @Published var appState: AppState = .empty
    @Published var identities: [String] = []
    @Published var selectedIdentity: String = ""
    @Published var profileOrEntPath: String = ""
    @Published var devices: [DeviceInfo] = []
    @Published var selectedDeviceUDID: String = ""
    @Published var applyBinaryPatches: Bool = true
    @Published var isRunning: Bool = false
    @Published var currentStage: String = ""
    @Published var logText: String = ""
    @Published var showLog: Bool = false
    @Published var resultState: ResultState = .idle

    let isDemoPreview: Bool

    enum AppState: Equatable {
        case empty
        case readyConverted
        case readyRawMacOS
        case invalid(String)
    }

    enum ResultState: Equatable {
        case idle
        case success(String)
        case failure(String)
    }

    init() {
        let env = ProcessInfo.processInfo.environment
        self.isDemoPreview = (env["STRAY_DEMO_PREVIEW"] == "1")
        if let forceLang = env["STRAY_DEMO_LANG"] {
            self.isSpanish = (forceLang.lowercased() == "es")
        }
        if isDemoPreview {
            self.appPath = "/Applications/Stray.app"
            self.appState = .readyRawMacOS
            let demoCert = "Apple Development: Alex Rivera (9X4K2M8P1Q)"
            self.identities = [demoCert]
            self.selectedIdentity = demoCert
            self.profileOrEntPath = "/Users/alex/Profiles/stray_increased_memory.mobileprovision"
            let demoDev = DeviceInfo(id: "DEMO-UDID", name: "iPhone 17 Pro Max", state: "connected")
            self.devices = [demoDev]
            self.selectedDeviceUDID = demoDev.id
        } else {
            refreshEnvironment()
        }
    }

    func t(_ en: String, _ es: String) -> String {
        isSpanish ? es : en
    }

    var canRun: Bool {
        !isRunning && (appState == .readyConverted || appState == .readyRawMacOS)
    }

    var buttonTitle: String {
        if isRunning {
            return currentStage.isEmpty ? t("Working…", "Procesando…") : currentStage
        }
        let needsConvert = (appState == .readyRawMacOS)
        if selectedIdentity.isEmpty {
            return needsConvert
                ? t("Convert & Patch Bundle", "Convertir y parchear app")
                : t("Patch & Compile Shims", "Parchear y compilar shims")
        }
        if selectedDeviceUDID.isEmpty {
            return needsConvert
                ? t("Convert, Patch & Sign", "Convertir, parchear y firmar")
                : t("Patch & Sign Bundle", "Parchear y firmar app")
        }
        return needsConvert
            ? t("Convert, Sign & Install on iPhone", "Convertir, firmar e instalar en iPhone")
            : t("Patch, Sign & Install on iPhone", "Parchear, firmar e instalar en iPhone")
    }

    func validateApp(path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        appPath = trimmed
        resultState = .idle
        let fm = FileManager.default
        guard !trimmed.isEmpty, fm.fileExists(atPath: trimmed) else {
            appState = .empty
            return
        }
        if fm.fileExists(atPath: trimmed + "/Stray-Mac-Shipping") {
            appState = .readyConverted
        } else if fm.fileExists(atPath: trimmed + "/Contents/MacOS/Stray-Mac-Shipping") {
            appState = .readyRawMacOS
        } else {
            appState = .invalid(t("Stray-Mac-Shipping was not found inside that bundle.",
                                  "No se encontró Stray-Mac-Shipping dentro de esa carpeta."))
        }
    }

    func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = t("Select Stray.app (macOS or converted iOS)", "Selecciona Stray.app (macOS o ya convertido)")
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.applicationBundle, .folder]
        if panel.runModal() == .OK, let url = panel.url {
            validateApp(path: url.path)
        }
    }

    func chooseProfileOrEntitlements() {
        let panel = NSOpenPanel()
        panel.title = t("Select .mobileprovision or entitlements.plist", "Selecciona .mobileprovision o entitlements.plist")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            profileOrEntPath = url.path
        }
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func refreshEnvironment() {
        guard !isDemoPreview else { return }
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

    private func parseStage(from chunk: String) {
        for line in chunk.split(separator: "\n") {
            let s = String(line)
            if let range = s.range(of: "=== STAGE: ") {
                let tail = s[range.upperBound...].replacingOccurrences(of: " ===", with: "")
                currentStage = tail
            }
        }
    }

    func runPatch() {
        guard canRun, !isDemoPreview else { return }
        guard let scriptPath = locateScript() else {
            resultState = .failure(t("Embedded install_stray_ios.sh not found.", "No se encontró install_stray_ios.sh interno."))
            return
        }

        isRunning = true
        resultState = .idle
        currentStage = t("Starting…", "Iniciando…")
        logText = ""

        let cleanBID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        var args = [scriptPath, "--app", appPath, "--bundle-id", cleanBID.isEmpty ? "com.strayonios.game" : cleanBID]
        if applyBinaryPatches { args.append("--patch-binary") }
        if !selectedIdentity.isEmpty { args.append(contentsOf: ["--sign", selectedIdentity]) }
        if !profileOrEntPath.isEmpty {
            if profileOrEntPath.lowercased().hasSuffix(".mobileprovision") {
                args.append(contentsOf: ["--profile", profileOrEntPath])
            } else {
                args.append(contentsOf: ["--entitlements", profileOrEntPath])
            }
        }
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
                    self.parseStage(from: chunk)
                }
            }

            do {
                try proc.run()
                proc.waitUntilExit()
                pipe.fileHandleForReading.readabilityHandler = nil
                let code = proc.terminationStatus
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.currentStage = ""
                    if code == 0 {
                        let msg = (!self.selectedDeviceUDID.isEmpty && !self.selectedIdentity.isEmpty)
                            ? self.t("Installed on your iPhone! Open Stray and tap ⚙ to customize HUD & Frame Gen.",
                                     "¡Instalado en tu iPhone! Abre Stray y toca ⚙ para ajustar el HUD y Frame Gen.")
                            : self.t("Finished cleanly — bundle is ready.", "Proceso completado — la app está lista.")
                        self.resultState = .success(msg)
                    } else {
                        self.showLog = true
                        self.resultState = .failure(self.t("Failed (code \(code)). See the log below.",
                                                           "Falló (código \(code)). Revisa el log abajo."))
                    }
                }
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.currentStage = ""
                    self.showLog = true
                    self.resultState = .failure(error.localizedDescription)
                }
            }
        }
    }
}

struct StepBadge: View {
    let number: String
    let title: String
    let amber: Color

    var body: some View {
        HStack(spacing: 7) {
            Text(number)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(.black)
                .frame(width: 17, height: 17)
                .background(Circle().fill(amber))
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.9)
                .foregroundColor(.white.opacity(0.55))
        }
    }
}

struct AmberCheckbox: View {
    @Binding var isOn: Bool
    let label: String
    let amber: Color

    var body: some View {
        Button(action: { isOn.toggle() }) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4.5)
                        .fill(isOn ? amber : Color.white.opacity(0.06))
                        .frame(width: 16, height: 16)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5)
                                .stroke(isOn ? amber : Color.white.opacity(0.22), lineWidth: 1)
                        )
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.black)
                    }
                }
                Text(label)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.86))
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ContentView: View {
    @StateObject private var vm = PatcherViewModel()
    @State private var isDropTargeted = false

    private let bg = Color(red: 0.051, green: 0.061, blue: 0.078)
    private let card = Color(red: 0.088, green: 0.104, blue: 0.132)
    private let stroke = Color.white.opacity(0.085)
    private let amber = Color(red: 1.0, green: 0.55, blue: 0.11)
    private let labelColWidth: CGFloat = 122

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(alignment: .center, spacing: 10) {
                Circle()
                    .fill(amber)
                    .frame(width: 9, height: 9)
                    .shadow(color: amber.opacity(0.85), radius: 6)
                Text("stray on iOS")
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                Text("patcher")
                    .font(.system(size: 21, weight: .light, design: .rounded))
                    .foregroundColor(.white.opacity(0.42))

                Spacer()

                // Bilingual toggle
                HStack(spacing: 2) {
                    langButton("ES", active: vm.isSpanish) { vm.isSpanish = true }
                    langButton("EN", active: !vm.isSpanish) { vm.isSpanish = false }
                }
                .padding(2)
                .background(Color.white.opacity(0.06))
                .clipShape(Capsule())

                Text("v1.0.3")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(amber)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(amber.opacity(0.14))
                    .overlay(Capsule().stroke(amber.opacity(0.28), lineWidth: 0.8))
                    .clipShape(Capsule())
            }

                // STEP 1: Game bundle
                VStack(alignment: .leading, spacing: 9) {
                    StepBadge(
                        number: "1",
                        title: vm.t("Game Copy (macOS or converted)", "Tu copia de Stray (macOS o convertida)"),
                        amber: amber
                    )

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(amber.opacity(0.13))
                                    .frame(width: 40, height: 40)
                                Image(systemName: vm.appPath.isEmpty ? "arrow.down.doc.fill" : "shippingbox.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundColor(amber)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                if vm.appPath.isEmpty {
                                    Text(vm.t("Drop Stray.app here", "Arrastra tu Stray.app aquí"))
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundColor(.white.opacity(0.94))
                                    Text(vm.t("Works directly with your Steam / Mac App Store copy, or an already converted bundle.",
                                              "Acepta directo tu copia de Steam / Mac App Store o un bundle ya convertido."))
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.white.opacity(0.46))
                                } else {
                                    HStack(spacing: 8) {
                                        Text(URL(fileURLWithPath: vm.appPath).lastPathComponent)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundColor(.white)
                                        statusBadge
                                    }
                                    Text(vm.appPath)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.44))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }

                            Spacer(minLength: 8)

                            Button(vm.t("Choose…", "Elegir…")) { vm.chooseApp() }
                                .buttonStyle(.bordered)
                        }

                        if vm.appState == .readyRawMacOS {
                            Divider().overlay(stroke)
                            HStack(spacing: 12) {
                                Text("BUNDLE ID")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundColor(.white.opacity(0.45))
                                    .frame(width: labelColWidth, alignment: .leading)
                                TextField("com.strayonios.game", text: $vm.bundleID)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.32)))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(stroke, lineWidth: 1))
                            }
                        }

                        if case .invalid(let msg) = vm.appState {
                            Label(msg, systemImage: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundColor(.red.opacity(0.9))
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 13)
                            .fill(isDropTargeted ? amber.opacity(0.11) : card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13)
                            .stroke(
                                isDropTargeted ? amber : stroke,
                                style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: vm.appPath.isEmpty ? [6, 4] : [])
                            )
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
                }

                // STEP 2: Signing & Device (strictly aligned 2-column rows!)
                VStack(alignment: .leading, spacing: 9) {
                    StepBadge(
                        number: "2",
                        title: vm.t("Signing & Destination", "Firma y dispositivo"),
                        amber: amber
                    )

                    VStack(alignment: .leading, spacing: 12) {
                        // Row A: Certificate
                        HStack(spacing: 12) {
                            rowLabel(vm.t("CERTIFICATE", "CERTIFICADO"))
                            Picker("", selection: $vm.selectedIdentity) {
                                Text(vm.t("Unsigned (patch only)", "Sin firmar (solo parchear)")).tag("")
                                ForEach(vm.identities, id: \.self) { id in
                                    Text(id).tag(id)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        // Row B: Profile / Entitlements
                        HStack(spacing: 12) {
                            rowLabel(vm.t("MEMORY PROFILE", "PERFIL MEMORIA"))
                            HStack(spacing: 8) {
                                Image(systemName: vm.profileOrEntPath.isEmpty ? "memorychip" : "checkmark.shield.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(vm.profileOrEntPath.isEmpty ? .white.opacity(0.38) : .green)
                                Text(vm.profileOrEntPath.isEmpty
                                     ? vm.t("Optional (.mobileprovision or entitlements.plist)", "Opcional (.mobileprovision o entitlements.plist)")
                                     : URL(fileURLWithPath: vm.profileOrEntPath).lastPathComponent)
                                    .font(.system(size: 12))
                                    .foregroundColor(vm.profileOrEntPath.isEmpty ? .white.opacity(0.45) : .white)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                if !vm.profileOrEntPath.isEmpty {
                                    Button(vm.t("Clear", "Quitar")) { vm.profileOrEntPath = "" }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 11))
                                        .foregroundColor(.white.opacity(0.55))
                                }
                                Button(vm.t("Choose…", "Elegir…")) { vm.chooseProfileOrEntitlements() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        // Row C: iPhone (now 100% left-aligned with rows above!)
                        HStack(spacing: 12) {
                            rowLabel("IPHONE")
                            HStack(spacing: 8) {
                                Picker("", selection: $vm.selectedDeviceUDID) {
                                    Text(vm.t("Save on Mac (don't install yet)", "Guardar en el Mac (no instalar aún)")).tag("")
                                    ForEach(vm.devices) { d in
                                        Text(d.displayName).tag(d.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Button(action: { vm.refreshEnvironment() }) {
                                    Image(systemName: "arrow.clockwise")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(vm.t("Refresh certificates & iPhones", "Actualizar certificados e iPhones"))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Divider().overlay(stroke)

                        AmberCheckbox(
                            isOn: $vm.applyBinaryPatches,
                            label: vm.t("Apply verified gameplay patches (GFur 8 fur shells + bone limit fix)",
                                        "Aplicar parches verificados (pelaje GFur de 8 capas + límite de huesos)"),
                            amber: amber
                        )
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 13).fill(card))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(stroke, lineWidth: 1))
                }

                // STEP 3: Action button + log toggle
                HStack(spacing: 10) {
                    Button(action: { vm.runPatch() }) {
                        HStack(spacing: 9) {
                            if vm.isRunning {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 12.5, weight: .bold))
                            }
                            Text(vm.buttonTitle)
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        .foregroundColor(vm.canRun ? Color.black.opacity(0.92) : .white.opacity(0.38))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 11)
                                .fill(
                                    vm.canRun
                                        ? LinearGradient(colors: [Color(red: 1.0, green: 0.62, blue: 0.18), amber],
                                                         startPoint: .top, endPoint: .bottom)
                                        : LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0.08)],
                                                         startPoint: .top, endPoint: .bottom)
                                )
                        )
                        .shadow(color: vm.canRun ? amber.opacity(0.28) : .clear, radius: 10, y: 3)
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.canRun)

                    Button(vm.showLog ? vm.t("Hide Log", "Ocultar log") : vm.t("Log", "Ver log")) {
                        withAnimation(.easeInOut(duration: 0.16)) { vm.showLog.toggle() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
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
                                Text(vm.logText.isEmpty ? vm.t("No output yet.", "Sin salida todavía.") : vm.logText)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.84))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .id("bottom")
                            }
                            .frame(height: 135)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.45)))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(stroke, lineWidth: 1))
                            .onChange(of: vm.logText) { _ in
                                proxy.scrollTo("bottom", anchor: .bottom)
                            }
                        }
                        Button(vm.t("Copy Log", "Copiar log")) { vm.copyToClipboard(vm.logText) }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.55))
                    }
                }
            }
        .padding(22)
        .frame(width: 680)
        .background(
            ZStack {
                bg
                RadialGradient(
                    colors: [amber.opacity(0.10), Color.clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 340
                )
            }
        )
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch vm.appState {
        case .readyRawMacOS:
            Text(vm.t("macOS app · auto-convert", "macOS · auto-conversión"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(amber)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(amber.opacity(0.15))
                .clipShape(Capsule())
        case .readyConverted:
            Text(vm.t("iOS bundle ready", "Bundle iOS listo"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.green)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.green.opacity(0.15))
                .clipShape(Capsule())
        default:
            EmptyView()
        }
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.8)
            .foregroundColor(.white.opacity(0.45))
            .frame(width: labelColWidth, alignment: .leading)
    }

    private func langButton(_ code: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(code)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(active ? .black : .white.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(active ? amber : Color.clear))
        }
        .buttonStyle(.plain)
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
