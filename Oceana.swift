import AppKit
import WebKit
import ServiceManagement

final class WallpaperWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, WKNavigationDelegate {
    private var windows: [WallpaperWindow] = []
    private var webViews: [WKWebView] = []
    private var statusItem: NSStatusItem?
    private var pendingRebuild: DispatchWorkItem?
    private let loginItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")

    private var siteDir: URL {
        Bundle.main.resourceURL!.appendingPathComponent("site", isDirectory: true)
    }

    private var indexFile: URL {
        siteDir.appendingPathComponent("index.html", isDirectory: false)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        buildWindows()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(didWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "🌊"

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        let reload = NSMenuItem(title: "Reload", action: #selector(reloadAll(_:)), keyEquivalent: "r")
        reload.target = self
        menu.addItem(reload)

        loginItem.action = #selector(toggleLogin(_:))
        loginItem.target = self
        menu.addItem(loginItem)

        menu.addItem(NSMenuItem.separator())

        let quit = NSMenuItem(title: "Quit Oceana", action: #selector(quit(_:)), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
        refreshLoginItem()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshLoginItem()
    }

    private func refreshLoginItem() {
        switch SMAppService.mainApp.status {
        case .enabled:
            loginItem.title = "Open at Login"
            loginItem.state = .on
        case .requiresApproval:
            loginItem.title = "Open at Login (needs approval)"
            loginItem.state = .mixed
        case .notFound:
            loginItem.title = "Open at Login (unavailable)"
            loginItem.state = .off
        default:
            loginItem.title = "Open at Login"
            loginItem.state = .off
        }
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            } else {
                try service.register()
                if service.status == .requiresApproval {
                    askForApproval()
                }
            }
        } catch {
            showError(error)
        }
        refreshLoginItem()
    }

    private func askForApproval() {
        let alert = NSAlert()
        alert.messageText = "Allow Oceana to open at login"
        alert.informativeText = "macOS needs you to switch Oceana on in System Settings > General > Login Items."
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't change Open at Login"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func reloadAll(_ sender: Any?) {
        for webView in webViews {
            load(webView)
        }
    }

    @objc private func quit(_ sender: Any?) {
        NSApp.terminate(nil)
    }

    @objc private func screensChanged(_ notification: Notification) {
        pendingRebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.buildWindows()
        }
        pendingRebuild = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    @objc private func didWake(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.buildWindows()
        }
    }

    private func tearDown() {
        for webView in webViews {
            webView.navigationDelegate = nil
            webView.stopLoading()
            webView.removeFromSuperview()
        }
        webViews.removeAll()
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
    }

    private func buildWindows() {
        tearDown()
        for screen in NSScreen.screens {
            let frame = screen.frame
            let window = WallpaperWindow(
                contentRect: frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.backgroundColor = .black
            window.isOpaque = true
            window.hasShadow = false
            window.animationBehavior = .none
            window.isExcludedFromWindowsMenu = true
            window.setFrame(frame, display: false)

            let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
            content.wantsLayer = true
            content.layer?.backgroundColor = NSColor.black.cgColor
            window.contentView = content

            let webView = makeWebView(frame: content.bounds)
            content.addSubview(webView)

            window.orderFrontRegardless()
            windows.append(window)
            webViews.append(webView)
            load(webView)
        }
    }

    private func makeWebView(frame: NSRect) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.suppressesIncrementalRendering = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: frame, configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.allowsMagnification = false
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.underPageBackgroundColor = .black
        webView.wantsLayer = true
        webView.layer?.backgroundColor = NSColor.black.cgColor
        webView.alphaValue = 0
        return webView
    }

    private func load(_ webView: WKWebView) {
        if FileManager.default.fileExists(atPath: indexFile.path) {
            webView.loadFileURL(indexFile, allowingReadAccessTo: siteDir)
        } else {
            let html = "<html><body style=\"background:#000;color:#666;font:16px -apple-system;display:flex;align-items:center;justify-content:center;height:100vh;margin:0\">Oceana: offline copy missing, run install.sh again</body></html>"
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.6
            webView.animator().alphaValue = 1
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.alphaValue = 0
        load(webView)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
