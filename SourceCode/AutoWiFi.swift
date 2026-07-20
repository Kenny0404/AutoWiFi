import Cocoa
import CoreWLAN
import Foundation
import Security

private let installedAppPath = "/Applications/AutoWiFi.app"
private let userScript = "/Library/Application Support/AutoWiFi/auto_wifi_login.sh"
private let networkHelper = "/Library/PrivilegedHelperTools/com.kenny.autowifi-network"
private let userConfigURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/AutoWiFi/Config.plist")

private struct NetworkProfile {
    let ssid: String
    let location: String
    let ipAddress: String
    let subnetMask: String
    let router: String
    let dnsPrimary: String
    let dnsSecondary: String
    let portalControllerURL: String
}

private struct AutoWiFiConfig {
    let setupCompleted: Bool
    let dhcpLocation: String
    let wifiService: String
    let wifiInterface: String
    let profiles: [NetworkProfile]

    func profile(for ssid: String) -> NetworkProfile? {
        profiles.first { $0.ssid == ssid }
    }

    static func load() -> AutoWiFiConfig {
        guard let data = try? Data(contentsOf: userConfigURL),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let values = object as? [String: Any] else {
            return AutoWiFiConfig(setupCompleted: false, dhcpLocation: "Automatic", wifiService: "Wi-Fi", wifiInterface: "en0", profiles: [])
        }
        func value(_ key: String, fallback: String) -> String {
            guard let string = values[key] as? String, !string.isEmpty else { return fallback }
            return string
        }
        let profiles = (values["Profiles"] as? [[String: Any]] ?? []).compactMap { profile -> NetworkProfile? in
            guard let ssid = profile["SSID"] as? String, !ssid.isEmpty,
                  let location = profile["Location"] as? String, !location.isEmpty,
                  let ipAddress = profile["IPAddress"] as? String,
                  let subnetMask = profile["SubnetMask"] as? String,
                  let router = profile["Router"] as? String,
                  let dnsPrimary = profile["DNSPrimary"] as? String else { return nil }
            return NetworkProfile(ssid: ssid,
                                  location: location,
                                  ipAddress: ipAddress,
                                  subnetMask: subnetMask,
                                  router: router,
                                  dnsPrimary: dnsPrimary,
                                  dnsSecondary: profile["DNSSecondary"] as? String ?? "",
                                  portalControllerURL: profile["PortalControllerURL"] as? String ?? "")
        }
        return AutoWiFiConfig(setupCompleted: values["SetupCompleted"] as? Bool ?? false,
                              dhcpLocation: value("DHCPLocation", fallback: "Automatic"),
                              wifiService: value("WiFiService", fallback: "Wi-Fi"),
                              wifiInterface: value("WiFiInterface", fallback: "en0"),
                              profiles: profiles)
    }

    func propertyListData() throws -> Data {
        let profileValues: [[String: String]] = profiles.map {
            ["SSID": $0.ssid, "Location": $0.location, "IPAddress": $0.ipAddress,
             "SubnetMask": $0.subnetMask, "Router": $0.router,
             "DNSPrimary": $0.dnsPrimary, "DNSSecondary": $0.dnsSecondary,
             "PortalControllerURL": $0.portalControllerURL]
        }
        let values: [String: Any] = ["SetupCompleted": setupCompleted,
                                     "DHCPLocation": dhcpLocation,
                                     "WiFiService": wifiService,
                                     "WiFiInterface": wifiInterface,
                                     "Profiles": profileValues]
        return try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    func saveAndRequestApply() throws {
        let data = try propertyListData()
        try FileManager.default.createDirectory(at: userConfigURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: userConfigURL, options: .atomic)
        let requestDirectory = URL(fileURLWithPath: "/Library/Application Support/AutoWiFi/Requests", isDirectory: true)
        try data.write(to: requestDirectory.appendingPathComponent("pending-config.plist"), options: .atomic)
        try Data("apply-config\n".utf8).write(to: requestDirectory.appendingPathComponent("action"), options: .atomic)
    }
}

private var config: AutoWiFiConfig { AutoWiFiConfig.load() }

struct CommandResult {
    let status: Int32
    let output: String
}

enum CommandRunner {
    static func run(_ executable: String, _ arguments: [String], input: Data? = nil) -> CommandResult {
        let process = Process()
        let stdout = Pipe()
        let stdin = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = stdout
        process.standardError = stdout
        if input != nil { process.standardInput = stdin }

        do {
            try process.run()
            if let input {
                stdin.fileHandleForWriting.write(input)
                try? stdin.fileHandleForWriting.close()
            }
            process.waitUntilExit()
            let data = stdout.fileHandleForReading.readDataToEndOfFile()
            return CommandResult(status: process.terminationStatus,
                                 output: String(data: data, encoding: .utf8) ?? "")
        } catch {
            return CommandResult(status: 127, output: error.localizedDescription)
        }
    }
}

final class AutoWiFiLogger {
    static let shared = AutoWiFiLogger()
    private let fileManager = FileManager.default
    private let logURL: URL

    private init() {
        let directory = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/AutoWiFi", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        logURL = directory.appendingPathComponent("AutoWiFi.log")
    }

    func write(_ message: String) {
        rotateIfNeeded()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if !fileManager.fileExists(atPath: logURL.path) {
            fileManager.createFile(atPath: logURL.path, contents: data)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: logURL) else { return }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch { }
    }

    private func rotateIfNeeded() {
        guard let attributes = try? fileManager.attributesOfItem(atPath: logURL.path),
              let size = attributes[.size] as? NSNumber,
              size.intValue >= 1_048_576 else { return }
        for index in stride(from: 3, through: 1, by: -1) {
            let destination = URL(fileURLWithPath: "\(logURL.path).\(index)")
            let source = index == 1 ? logURL : URL(fileURLWithPath: "\(logURL.path).\(index - 1)")
            if fileManager.fileExists(atPath: destination.path) { try? fileManager.removeItem(at: destination) }
            if fileManager.fileExists(atPath: source.path) { try? fileManager.moveItem(at: source, to: destination) }
        }
    }
}

struct PortalState: Codable {
    var status: String
    var message: String
    var updatedAt: Date
}

enum PortalStateStore {
    private static var url: URL {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AutoWiFi", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("status.json")
    }

    static func read() -> PortalState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PortalState.self, from: data)
    }

    static func write(status: String, message: String) {
        let value = PortalState(status: status, message: message, updatedAt: Date())
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

struct Credentials {
    let username: String
    let password: String
}

enum KeychainStore {
    private static let service = "com.kenny.autowifi.portal"

    static func load() -> Credentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let dictionary = result as? [String: Any],
              let username = dictionary[kSecAttrAccount as String] as? String,
              let data = dictionary[kSecValueData as String] as? Data,
              let password = String(data: data, encoding: .utf8),
              !username.isEmpty, !password.isEmpty else { return nil }
        return Credentials(username: username, password: password)
    }

    static func save(username: String, password: String) -> OSStatus {
        _ = delete()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: username,
            kSecAttrLabel as String: "AutoWiFi Portal",
            kSecValueData as String: Data(password.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        return SecItemAdd(query as CFDictionary, nil)
    }

    @discardableResult
    static func delete() -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        return SecItemDelete(query as CFDictionary)
    }
}

enum NetworkState {
    static func ssid() -> String {
        let result = CommandRunner.run("/usr/sbin/networksetup", ["-getairportnetwork", config.wifiInterface])
        if result.status == 0, let separator = result.output.firstIndex(of: ":") {
            let value = result.output[result.output.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty && !value.contains("not associated") && !value.contains("power is currently off") {
                return value
            }
        }

        let output = CommandRunner.run("/usr/sbin/system_profiler", ["SPAirPortDataType"]).output
        let lines = output.components(separatedBy: .newlines)
        var found = false
        for line in lines {
            if line.contains("Current Network Information:") { found = true; continue }
            if found, line.hasPrefix("            "), !line.hasPrefix("                ") {
                return line.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ":", with: "")
            }
        }
        return ""
    }

    static func location() -> String {
        CommandRunner.run("/usr/sbin/networksetup", ["-getcurrentlocation"]).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func helperStatus() -> [String: String] {
        let result = CommandRunner.run(networkHelper, ["status"])
        var values: [String: String] = [:]
        for line in result.output.components(separatedBy: .newlines) {
            guard let separator = line.firstIndex(of: "=") else { continue }
            values[String(line[..<separator])] = String(line[line.index(after: separator)...])
        }
        return values
    }
}

enum PortalLogin {
    private static let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent("com.kenny.autowifi.portal.lock")

    static func run(manual: Bool) -> Int32 {
        let logger = AutoWiFiLogger.shared
        let previousStatus = PortalStateStore.read()?.status
        let ssid = NetworkState.ssid()
        guard let profile = config.profile(for: ssid) else {
            if manual { notify("目前 Wi‑Fi 沒有固定 IP 設定") }
            return 10
        }
        guard !profile.portalControllerURL.isEmpty else {
            if manual { notify("此 Wi‑Fi 未設定 Portal") }
            return 10
        }
        guard NetworkState.location() == profile.location else {
            PortalStateStore.write(status: "waiting", message: "等待固定 IP 生效")
            if previousStatus != "waiting" {
                logger.write("Portal login deferred: configured network location is not active")
            }
            return 11
        }

        guard let credentials = KeychainStore.load() else {
            PortalStateStore.write(status: "missing_credentials", message: "尚未設定 Portal 帳密")
            if previousStatus != "missing_credentials" {
                logger.write("Portal login stopped: credentials are missing from Keychain")
            }
            if manual || previousStatus != "missing_credentials" { notify("請先設定 Portal 帳密") }
            return 12
        }

        if internetIsReachable() {
            PortalStateStore.write(status: "online", message: "網路已連線")
            if previousStatus != "online" {
                logger.write("Portal login skipped: internet is already reachable")
            }
            return 0
        }

        do {
            try FileManager.default.createDirectory(at: lockURL, withIntermediateDirectories: false)
        } catch {
            logger.write("Portal login skipped: another login is running")
            return 75
        }
        defer { try? FileManager.default.removeItem(at: lockURL) }

        PortalStateStore.write(status: "logging_in", message: "正在登入 Portal")
        let delays: [UInt32] = [0, 2, 4, 6, 8, 10]
        for (index, delay) in delays.enumerated() {
            if delay > 0 { sleep(delay) }
            let result = submit(credentials, controllerURL: profile.portalControllerURL)
            let httpStatus = extractHTTPStatus(result.output)
            if result.output.localizedCaseInsensitiveContains("Authentication successful") || internetIsReachable() {
                PortalStateStore.write(status: "online", message: "Portal 登入成功")
                logger.write("Portal login succeeded on attempt \(index + 1)")
                notify("公司 Wi‑Fi 已登入")
                return 0
            }
            logger.write("Portal attempt \(index + 1) failed: curl_exit=\(result.status), http_status=\(httpStatus)")
        }

        PortalStateStore.write(status: "failed", message: "Portal 登入失敗")
        logger.write("Portal login failed after 6 bounded attempts")
        notify("Portal 登入失敗，請執行網路診斷")
        return 13
    }

    private static func internetIsReachable() -> Bool {
        let result = CommandRunner.run("/usr/bin/curl", [
            "-s", "--connect-timeout", "3", "--max-time", "5",
            "http://captive.apple.com/hotspot-detect.html"
        ])
        return result.status == 0 && result.output.localizedCaseInsensitiveContains("Success")
    }

    private static func submit(_ credentials: Credentials, controllerURL: String) -> CommandResult {
        let body = "user=\(formEncode(credentials.username))&password=\(formEncode(credentials.password))&Login=\(formEncode("登入"))"
        return CommandRunner.run("/usr/bin/curl", [
            "-k", "-sS", "-i", "--connect-timeout", "5", "--max-time", "8",
            "-X", "POST", controllerURL,
            "-H", "Host: securelogin.arubanetworks.com",
            "-H", "Content-Type: application/x-www-form-urlencoded",
            "-H", "User-Agent: AutoWiFi/2.0",
            "--data-binary", "@-"
        ], input: Data(body.utf8))
    }

    private static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static func extractHTTPStatus(_ output: String) -> String {
        for line in output.components(separatedBy: .newlines) where line.hasPrefix("HTTP/") {
            let parts = line.split(separator: " ")
            if parts.count > 1 { return String(parts[1]) }
        }
        return "none"
    }

    static func notify(_ message: String) {
        _ = CommandRunner.run("/usr/bin/osascript", ["-e", "display notification \"\(message)\" with title \"AutoWiFi\""])
    }
}

final class WiFiEventWatcher: NSObject, CWEventDelegate {
    private let client = CWWiFiClient.shared()
    private let queue = DispatchQueue(label: "com.kenny.autowifi.wifi-events")
    private let requestURL = URL(fileURLWithPath: "/Library/Application Support/AutoWiFi/Requests/action")
    private var pendingWork: DispatchWorkItem?

    func start() throws {
        client.delegate = self
        try client.startMonitoringEvent(with: .ssidDidChange)
        try client.startMonitoringEvent(with: .linkDidChange)
        scheduleReconcile(reason: "watcher started", delay: 0)
    }

    func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
        scheduleReconcile(reason: "SSID changed on \(interfaceName)")
    }

    func linkDidChangeForWiFiInterface(withName interfaceName: String) {
        scheduleReconcile(reason: "Wi-Fi link changed on \(interfaceName)")
    }

    private func scheduleReconcile(reason: String, delay: TimeInterval = 1.5) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pendingWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.requestReconcile(reason: reason)
            }
            self.pendingWork = work
            self.queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func requestReconcile(reason: String) {
        do {
            try Data("reconcile\n".utf8).write(to: requestURL, options: .atomic)
            AutoWiFiLogger.shared.write("Network reconcile requested: \(reason)")
            queue.asyncAfter(deadline: .now() + 4) {
                _ = PortalLogin.run(manual: false)
            }
        } catch {
            AutoWiFiLogger.shared.write("Network reconcile request failed: \(error.localizedDescription)")
        }
    }
}

private final class ProfileSettingsController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private let baseConfig: AutoWiFiConfig
    private var profiles: [NetworkProfile]
    private let tableView = NSTableView()
    private let window: NSWindow
    private(set) var result: AutoWiFiConfig?

    init(config: AutoWiFiConfig) {
        baseConfig = config
        profiles = config.profiles
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 420),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        buildWindow()
    }

    func runModal() -> AutoWiFiConfig? {
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.runModal(for: window)
        return result
    }

    private func buildWindow() {
        window.title = "AutoWiFi 固定 IP 設定"
        window.delegate = self
        guard let content = window.contentView else { return }

        let columns: [(String, String, CGFloat)] = [
            ("ssid", "SSID", 170), ("ip", "IP 位址", 140),
            ("router", "Router", 140), ("location", "網路位置", 230)
        ]
        for (identifier, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = title
            column.width = width
            tableView.addTableColumn(column)
        }
        tableView.delegate = self
        tableView.dataSource = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.doubleAction = #selector(editSelected)
        tableView.target = self

        let scrollView = NSScrollView(frame: NSRect(x: 20, y: 70, width: 720, height: 325))
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.documentView = tableView
        content.addSubview(scrollView)

        let add = button("新增…", #selector(addProfile), x: 20)
        let edit = button("編輯…", #selector(editSelected), x: 105)
        let delete = button("刪除", #selector(deleteSelected), x: 190)
        let cancel = button("取消", #selector(cancelChanges), x: 570)
        let save = button("儲存並套用", #selector(saveChanges), x: 655, width: 95)
        [add, edit, delete, cancel, save].forEach(content.addSubview)
    }

    private func button(_ title: String, _ action: Selector, x: CGFloat, width: CGFloat = 75) -> NSButton {
        let button = NSButton(frame: NSRect(x: x, y: 20, width: width, height: 32))
        button.title = title
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        return button
    }

    func numberOfRows(in tableView: NSTableView) -> Int { profiles.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < profiles.count, let identifier = tableColumn?.identifier.rawValue else { return nil }
        let profile = profiles[row]
        let value: String
        switch identifier {
        case "ssid": value = profile.ssid
        case "ip": value = profile.ipAddress
        case "router": value = profile.router
        default: value = profile.location
        }
        let field = NSTextField(labelWithString: value)
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    @objc private func addProfile() {
        if let profile = editProfile(nil, replacing: nil) {
            profiles.append(profile)
            tableView.reloadData()
            tableView.selectRowIndexes(IndexSet(integer: profiles.count - 1), byExtendingSelection: false)
        }
    }

    @objc private func editSelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < profiles.count else { return }
        if let profile = editProfile(profiles[row], replacing: row) {
            profiles[row] = profile
            tableView.reloadData()
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    @objc private func deleteSelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < profiles.count else { return }
        let alert = NSAlert()
        alert.messageText = "刪除 \(profiles[row].ssid)？"
        alert.informativeText = "儲存後，此 SSID 將改用 Automatic DHCP。"
        alert.addButton(withTitle: "刪除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        profiles.remove(at: row)
        tableView.reloadData()
    }

    @objc private func saveChanges() {
        result = AutoWiFiConfig(setupCompleted: true,
                                dhcpLocation: baseConfig.dhcpLocation,
                                wifiService: baseConfig.wifiService,
                                wifiInterface: baseConfig.wifiInterface,
                                profiles: profiles)
        NSApp.stopModal()
        window.orderOut(nil)
    }

    @objc private func cancelChanges() {
        NSApp.stopModal()
        window.orderOut(nil)
    }

    func windowWillClose(_ notification: Notification) { NSApp.stopModal() }

    private func editProfile(_ existing: NetworkProfile?, replacing index: Int?) -> NetworkProfile? {
        let fields = (0..<7).map { _ in NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)) }
        let labels = ["SSID", "IP 位址", "Subnet Mask", "Router", "主要 DNS", "次要 DNS（可空白）", "Portal URL（可空白）"]
        let values = existing.map { [$0.ssid, $0.ipAddress, $0.subnetMask, $0.router, $0.dnsPrimary, $0.dnsSecondary, $0.portalControllerURL] }
            ?? ["", "", "255.255.255.0", "", "", "", ""]
        for (field, value) in zip(fields, values) { field.stringValue = value }
        let grid = NSGridView(views: zip(labels, fields).map { [NSTextField(labelWithString: $0.0), $0.1] })
        grid.rowSpacing = 7
        grid.columnSpacing = 12

        let alert = NSAlert()
        alert.messageText = existing == nil ? "新增固定 IP 設定" : "編輯固定 IP 設定"
        alert.accessoryView = grid
        alert.addButton(withTitle: "確定")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }

        let cleaned = fields.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !cleaned[0].isEmpty,
              [cleaned[1], cleaned[2], cleaned[3], cleaned[4]].allSatisfy(isIPv4),
              (cleaned[5].isEmpty || isIPv4(cleaned[5])) else {
            showValidationError("SSID 不可空白，IP、Mask、Router 與 DNS 必須是有效的 IPv4 位址。")
            return editProfile(existing, replacing: index)
        }
        if profiles.enumerated().contains(where: { $0.offset != index && $0.element.ssid == cleaned[0] }) {
            showValidationError("SSID 不可重複。")
            return editProfile(existing, replacing: index)
        }
        if !cleaned[6].isEmpty {
            guard let url = URL(string: cleaned[6]), ["http", "https"].contains(url.scheme ?? "") else {
                showValidationError("Portal URL 必須是有效的 http 或 https URL。")
                return editProfile(existing, replacing: index)
            }
        }
        var location = existing?.location ?? "AutoWiFi - \(cleaned[0])"
        if let existing, existing.location.hasPrefix("AutoWiFi - "), existing.ssid != cleaned[0] {
            location = "AutoWiFi - \(cleaned[0])"
        }
        if profiles.enumerated().contains(where: { $0.offset != index && $0.element.location == location }) {
            showValidationError("產生的網路位置名稱與現有設定重複。")
            return editProfile(existing, replacing: index)
        }
        return NetworkProfile(ssid: cleaned[0], location: location, ipAddress: cleaned[1],
                              subnetMask: cleaned[2], router: cleaned[3], dnsPrimary: cleaned[4],
                              dnsSecondary: cleaned[5], portalControllerURL: cleaned[6])
    }

    private func isIPv4(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard !part.isEmpty, part.count <= 3, let number = Int(part) else { return false }
            return number >= 0 && number <= 255
        }
    }

    private func showValidationError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "設定不正確"
        alert.informativeText = message
        alert.runModal()
    }
}

final class MenuAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let credentialOnly: Bool
    private var statusItem: NSStatusItem!
    private var statusTimer: Timer?
    private var isRefreshingStatus = false
    private let ssidItem = NSMenuItem(title: "SSID：讀取中", action: nil, keyEquivalent: "")
    private let modeItem = NSMenuItem(title: "模式：讀取中", action: nil, keyEquivalent: "")
    private let ipItem = NSMenuItem(title: "IPv4：讀取中", action: nil, keyEquivalent: "")
    private let portalItem = NSMenuItem(title: "Portal：尚無狀態", action: nil, keyEquivalent: "")

    init(credentialOnly: Bool = false) {
        self.credentialOnly = credentialOnly
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "wifi.circle", accessibilityDescription: "AutoWiFi")

        let menu = NSMenu()
        menu.delegate = self
        [ssidItem, modeItem, ipItem, portalItem].forEach { $0.isEnabled = false; menu.addItem($0) }
        menu.addItem(.separator())
        menu.addItem(item("連接公司 Wi‑Fi", #selector(connectCompany)))
        menu.addItem(item("切換為 DHCP", #selector(useDHCP)))
        menu.addItem(item("重新執行 Portal 登入", #selector(loginPortal)))
        menu.addItem(.separator())
        menu.addItem(item("固定 IP 設定…", #selector(editProfiles)))
        menu.addItem(item("設定／更新 Portal 帳密…", #selector(editCredentials)))
        menu.addItem(item("清除 Portal 帳密…", #selector(clearCredentials)))
        menu.addItem(item("執行網路診斷…", #selector(diagnose)))
        menu.addItem(item("查看日誌", #selector(viewLogs)))
        menu.addItem(.separator())
        menu.addItem(item("退出", #selector(quit), key: "q"))
        statusItem.menu = menu
        refreshStatusAsync()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.refreshStatusAsync()
        }
        if credentialOnly {
            NSApplication.shared.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { [weak self] in
                self?.presentCredentialEditor(terminateAfter: true)
            }
        } else if !config.setupCompleted {
            DispatchQueue.main.async { [weak self] in self?.editProfiles() }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        updatePortalStatus()
        refreshStatusAsync()
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func refreshStatusAsync() {
        guard !isRefreshingStatus else { return }
        isRefreshingStatus = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let values = NetworkState.helperStatus()
            DispatchQueue.main.async {
                self?.applyNetworkStatus(values)
                self?.isRefreshingStatus = false
            }
        }
    }

    private func applyNetworkStatus(_ values: [String: String]) {
        let ssid = values["ssid"].flatMap { $0.isEmpty ? nil : $0 } ?? "未連線"
        let location = values["location"] ?? "未知"
        let mode = values["ipv4_mode"] ?? "unknown"
        let ip = values["ip_address"].flatMap { $0.isEmpty ? nil : $0 } ?? "尚未取得"
        ssidItem.title = "SSID：\(ssid)"
        modeItem.title = "模式：\(location)（\(mode.uppercased())）"
        ipItem.title = "IPv4：\(ip)"
        updatePortalStatus()
    }

    private func updatePortalStatus() {
        if let state = PortalStateStore.read() {
            portalItem.title = "Portal：\(state.message)"
        } else {
            portalItem.title = "Portal：尚無狀態"
        }
    }

    @objc private func connectCompany() { runUserScript("connect") }
    @objc private func useDHCP() { runUserScript("dhcp") }

    @objc private func loginPortal() {
        let executable = Bundle.main.executablePath ?? "\(installedAppPath)/Contents/MacOS/AutoWiFi"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["--login"]
        try? process.run()
    }

    @objc private func editCredentials() { presentCredentialEditor(terminateAfter: false) }

    @objc private func editProfiles() {
        let controller = ProfileSettingsController(config: config)
        guard let updated = controller.runModal() else { return }
        do {
            try updated.saveAndRequestApply()
            let alert = NSAlert()
            alert.messageText = "設定已送出"
            alert.informativeText = "AutoWiFi 正在更新網路位置，完成後會依目前 SSID 重新切換。"
            alert.runModal()
        } catch {
            let alert = NSAlert()
            alert.messageText = "無法儲存固定 IP 設定"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func clearCredentials() {
        let alert = NSAlert()
        alert.messageText = "清除 Portal 帳密？"
        alert.informativeText = "清除後 AutoWiFi 不會再自動登入，直到重新設定帳密。"
        alert.addButton(withTitle: "清除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        _ = KeychainStore.delete()
        PortalStateStore.write(status: "missing_credentials", message: "尚未設定 Portal 帳密")
        updatePortalStatus()
    }

    @objc private func diagnose() {
        let result = CommandRunner.run(userScript, ["diagnose"])
        let alert = NSAlert()
        alert.messageText = result.status == 0 ? "AutoWiFi 網路診斷" : "診斷執行失敗"
        alert.informativeText = result.output
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    @objc private func viewLogs() {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/AutoWiFi/AutoWiFi.log").path
        _ = CommandRunner.run("/usr/bin/open", [path])
    }

    @objc private func quit() { NSApplication.shared.terminate(nil) }

    private func runUserScript(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: userScript)
        process.arguments = [command]
        try? process.run()
    }

    func presentCredentialEditor(terminateAfter: Bool) {
        let alert = NSAlert()
        alert.messageText = "設定公司 Portal 帳密"
        alert.informativeText = "帳密只會儲存在目前使用者的 macOS Keychain。"
        alert.addButton(withTitle: "儲存")
        alert.addButton(withTitle: "取消")

        let username = NSTextField(frame: NSRect(x: 0, y: 34, width: 320, height: 24))
        username.placeholderString = "帳號"
        username.stringValue = KeychainStore.load()?.username ?? ""
        let password = NSSecureTextField(frame: NSRect(x: 0, y: 2, width: 320, height: 24))
        password.placeholderString = "密碼"
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 62))
        view.addSubview(username)
        view.addSubview(password)
        alert.accessoryView = view

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            let user = username.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = password.stringValue
            if user.isEmpty || pass.isEmpty {
                let error = NSAlert()
                error.messageText = "帳號與密碼不可空白"
                error.runModal()
            } else {
                let status = KeychainStore.save(username: user, password: pass)
                if status == errSecSuccess {
                    PortalStateStore.write(status: "ready", message: "帳密已設定，等待登入")
                    AutoWiFiLogger.shared.write("Portal credentials updated in Keychain")
                } else {
                    let error = NSAlert()
                    error.messageText = "無法寫入 Keychain"
                    error.informativeText = "錯誤代碼：\(status)"
                    error.runModal()
                }
            }
        }
        updatePortalStatus()
        if terminateAfter { NSApplication.shared.terminate(nil) }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--watch") {
    let watcher = WiFiEventWatcher()
    do {
        try watcher.start()
        RunLoop.main.run()
    } catch {
        AutoWiFiLogger.shared.write("Wi-Fi event monitoring failed: \(error.localizedDescription)")
        exit(70)
    }
} else if arguments.contains("--auto") {
    exit(PortalLogin.run(manual: false))
} else if arguments.contains("--login") {
    exit(PortalLogin.run(manual: true))
} else {
    let app = NSApplication.shared
    let delegate = MenuAppDelegate(credentialOnly: arguments.contains("--credentials"))
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
