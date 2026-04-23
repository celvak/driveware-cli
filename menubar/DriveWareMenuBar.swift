// DriveWare menu bar — minimal AppKit status item driven by shelling out to bin scripts.
// Build: ../menubar/build.sh   (writes DriveWare.app bundle)
//
// The app does not vendor business logic — it's a thin presenter over the bash scripts.
import AppKit
import Foundation

// ---- Repo location ----
//
// Resolution order:
//   1. $DRIVEWARE_REPO env var
//   2. UserDefaults key "repoPath"
//   3. fallback: walk upward from the .app bundle until a `.driveware-bucket`
//      sibling appears (works during dev when the .app sits inside the repo).
//   4. last resort: the parent of the bundle's parent (the repo root if the
//      .app is at <repo>/menubar/DriveWare.app)
final class RepoLocator {
    static let shared = RepoLocator()
    private(set) var repoPath: String

    private init() {
        if let env = ProcessInfo.processInfo.environment["DRIVEWARE_REPO"], !env.isEmpty {
            repoPath = env
        } else if let saved = UserDefaults.standard.string(forKey: "repoPath"), !saved.isEmpty {
            repoPath = saved
        } else {
            repoPath = RepoLocator.discover() ?? NSHomeDirectory()
        }
    }

    func set(_ path: String) {
        repoPath = path
        UserDefaults.standard.set(path, forKey: "repoPath")
    }

    private static func discover() -> String? {
        let bundlePath = Bundle.main.bundleURL.deletingLastPathComponent().path
        var dir = URL(fileURLWithPath: bundlePath)
        for _ in 0..<8 {
            let marker = dir.appendingPathComponent(".driveware-bucket")
            let bin = dir.appendingPathComponent("bin/driveware-setup.sh")
            if FileManager.default.fileExists(atPath: marker.path)
                || FileManager.default.fileExists(atPath: bin.path) {
                return dir.path
            }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    var bucket: String? {
        let p = (repoPath as NSString).appendingPathComponent(".driveware-bucket")
        return try? String(contentsOfFile: p, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// ---- Shell wrapper ----
struct Shell {
    @discardableResult
    static func run(_ argv: [String], waitForExit: Bool = true, timeout: TimeInterval = 10) -> (code: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-lc"] + [argv.joined(separator: " ")]
        let outPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = outPipe
        do { try p.run() } catch { return (-1, "\(error)") }
        if !waitForExit { return (0, "") }

        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { p.terminate() }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        let s = String(data: data, encoding: .utf8) ?? ""
        return (p.terminationStatus, s)
    }

    @discardableResult
    static func script(_ rel: String, _ args: [String] = [], waitForExit: Bool = true) -> (code: Int32, out: String) {
        let path = (RepoLocator.shared.repoPath as NSString).appendingPathComponent(rel)
        guard FileManager.default.isExecutableFile(atPath: path) else { return (-1, "not found: \(path)") }
        return run(([path] + args).map { "\"\($0)\"" }, waitForExit: waitForExit)
    }
}

// ---- State polling ----
final class AppState {
    static let shared = AppState()
    private(set) var isMounted = false
    private(set) var bucket: String?
    private(set) var lastSync: String = "never"
    private(set) var networkPolicy: String = "none"
    private(set) var networkOK = true

    func refresh() {
        bucket = RepoLocator.shared.bucket
        let mountPoint = ("\(NSHomeDirectory())/driveware")
        let m = Shell.run(["mount"]).out
        isMounted = m.contains(" \(mountPoint) ")

        // Network policy
        let net = Shell.script("bin/driveware-network.sh", ["status"]).out
        if let line = net.split(separator: "\n").first(where: { $0.contains("policy=") }) {
            networkPolicy = String(line.split(separator: "=", maxSplits: 1)[1])
        } else {
            networkPolicy = "none"
        }
        networkOK = net.contains("PASS")

        // Last sync from rclone log (best-effort)
        let logPath = (RepoLocator.shared.repoPath as NSString).appendingPathComponent("logs/driveware.log")
        if let content = try? String(contentsOfFile: logPath, encoding: .utf8) {
            if let last = content.split(separator: "\n").last(where: { $0.contains(":") }) {
                let str = String(last)
                if str.count > 19 { lastSync = String(str.prefix(19)) }
            }
        }
    }
}

// ---- Menu bar app ----
final class StatusController: NSObject, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var pollTimer: Timer?

    override init() {
        super.init()
        if let btn = item.button {
            btn.image = NSImage(systemSymbolName: "externaldrive.connected.to.line.below", accessibilityDescription: "DriveWare")
        }
        rebuildMenu()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            AppState.shared.refresh()
            DispatchQueue.main.async { self?.rebuildMenu() }
        }
        AppState.shared.refresh()
        rebuildMenu()
    }

    func rebuildMenu() {
        let menu = NSMenu()
        let s = AppState.shared

        // Header — bucket / mount
        let header = NSMenuItem()
        header.title = "DriveWare"
        header.attributedTitle = NSAttributedString(string: "DriveWare", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])
        menu.addItem(header)
        menu.addItem(NSMenuItem.separator())

        let bucketItem = NSMenuItem(title: "Bucket: \(s.bucket ?? "not configured")", action: nil, keyEquivalent: "")
        bucketItem.isEnabled = false
        menu.addItem(bucketItem)

        let mountItem = NSMenuItem(title: s.isMounted ? "● Mounted at ~/driveware" : "○ Unmounted", action: nil, keyEquivalent: "")
        mountItem.isEnabled = false
        menu.addItem(mountItem)

        let netItem = NSMenuItem(title: "Network: policy=\(s.networkPolicy) — \(s.networkOK ? "PASS" : "BLOCK")", action: nil, keyEquivalent: "")
        netItem.isEnabled = false
        menu.addItem(netItem)

        let lastItem = NSMenuItem(title: "Last sync: \(s.lastSync)", action: nil, keyEquivalent: "")
        lastItem.isEnabled = false
        menu.addItem(lastItem)

        menu.addItem(NSMenuItem.separator())

        // Actions
        let toggle = NSMenuItem(title: s.isMounted ? "Unmount" : "Mount", action: #selector(toggleMount(_:)), keyEquivalent: "m")
        toggle.target = self
        menu.addItem(toggle)

        let openFinder = NSMenuItem(title: "Open in Finder", action: #selector(openMountInFinder(_:)), keyEquivalent: "o")
        openFinder.target = self
        menu.addItem(openFinder)

        let openDash = NSMenuItem(title: "Open Dashboard…", action: #selector(openDashboard(_:)), keyEquivalent: "d")
        openDash.target = self
        menu.addItem(openDash)

        menu.addItem(NSMenuItem.separator())

        let setRepo = NSMenuItem(title: "Set Repo Path…", action: #selector(pickRepo(_:)), keyEquivalent: "")
        setRepo.target = self
        menu.addItem(setRepo)

        let about = NSMenuItem(title: "About DriveWare", action: #selector(showAbout(_:)), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        menu.addItem(NSMenuItem.separator())

        let quit = NSMenuItem(title: "Quit", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        item.menu = menu
    }

    @objc func toggleMount(_ sender: Any) {
        let script = AppState.shared.isMounted ? "bin/driveware-unmount.sh" : "bin/driveware-mount.sh"
        DispatchQueue.global().async {
            _ = Shell.script(script)
            DispatchQueue.main.async {
                AppState.shared.refresh()
                self.rebuildMenu()
            }
        }
    }

    @objc func openMountInFinder(_ sender: Any) {
        let mp = "\(NSHomeDirectory())/driveware"
        NSWorkspace.shared.open(URL(fileURLWithPath: mp))
    }

    @objc func openDashboard(_ sender: Any) {
        // Best-effort: start dashboard if not running, then open browser
        DispatchQueue.global().async {
            _ = Shell.script("bin/driveware-dashboard.sh", ["start"])
            usleep(500_000)
            DispatchQueue.main.async {
                NSWorkspace.shared.open(URL(string: "http://127.0.0.1:7777/")!)
            }
        }
    }

    @objc func pickRepo(_ sender: Any) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Select your DriveWare repo (the directory containing bin/, dashboard/, etc.)"
        if panel.runModal() == .OK, let url = panel.url {
            RepoLocator.shared.set(url.path)
            AppState.shared.refresh()
            rebuildMenu()
        }
    }

    @objc func showAbout(_ sender: Any) {
        let alert = NSAlert()
        alert.messageText = "DriveWare"
        alert.informativeText = "Dev-aware cloud workspace.\nRepo: \(RepoLocator.shared.repoPath)"
        alert.alertStyle = .informational
        alert.runModal()
    }
}

// ---- App ----
final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: StatusController?
    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = StatusController()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // no Dock icon
let delegate = AppDelegate()
app.delegate = delegate
app.run()
