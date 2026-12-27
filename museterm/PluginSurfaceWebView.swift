import AppKit
import Foundation
import WebKit

/// Custom WKWebView supporting precise OS-level click-through outside reported CSS hit regions
/// (used for the floating desktop pet) and a core-owned native context menu.
final class PluginHitTestWebView: WKWebView {
    /// When true, clicks outside `hitRegions` pass straight through to underlying macOS windows.
    var hitTestRegionsEnabled = false
    /// Rectangles in CSS viewport coordinates (top-left origin, in points).
    /// Starts empty so transparent stage panels stay click-through until the widget reports its regions.
    var hitRegions: [CGRect] = []
    /// Optional core-owned context menu builder (used by desktop pet so Core Quiet Gate is always reachable).
    var contextMenuProvider: (() -> NSMenu?)?

    /// Converts a point in this view's local coordinates to CSS viewport coordinates (top-left origin)
    /// and checks whether it falls inside any active hit region.
    func containsHitPoint(localPoint: NSPoint) -> Bool {
        guard bounds.contains(localPoint) else { return false }
        guard hitTestRegionsEnabled else { return true }
        let cssY = isFlipped ? localPoint.y : (bounds.height - localPoint.y)
        let cssPoint = CGPoint(x: localPoint.x, y: cssY)
        return hitRegions.contains(where: { $0.contains(cssPoint) })
    }

    /// Checks whether a point in global screen coordinates hits an interactive region of this view.
    func containsHitPoint(screenPoint: NSPoint) -> Bool {
        guard let window else { return false }
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        let localPoint = convert(windowPoint, from: nil)
        return containsHitPoint(localPoint: localPoint)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard hitTestRegionsEnabled else {
            return super.hitTest(point)
        }
        let local = convert(point, from: superview)
        guard containsHitPoint(localPoint: local) else {
            return nil
        }
        return super.hitTest(point)
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        if let custom = contextMenuProvider?() {
            menu.removeAllItems()
            for item in custom.items {
                custom.removeItem(item)
                menu.addItem(item)
            }
        }
        super.willOpenMenu(menu, with: event)
    }
}

/// Shared coordinator powering zero-worker sandboxed WebView plugin surfaces (`modal` and `stage`).
/// - Non-persistent WKWebsiteDataStore
/// - Strict local-file navigation boundary confined to `plugin.directory`
/// - Exposes `window.museterm = { invoke, onEvent, setHitRegions, beginDrag, dragMove, endDrag, pluginId, surfaceId, surfaceKind, locale, theme, skin }`
/// - Live-syncs MuseTerm's 40 visual skins via CSS variables (`--mt-*`)
@MainActor
final class PluginSurfaceWebCoordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let plugin: TerminalPlugin
    let surfaceID: String
    let surfaceKind: String // "modal" | "stage"
    let hostBridge: TerminalPluginHostBridge
    let onDragEvent: ((String, [String: Any]) -> Void)?
    let onInteractiveFocusChange: ((Bool) -> Void)?
    let onContextMenuRequest: (() -> NSMenu?)?
    let onHitRegionsChange: (([CGRect]) -> Void)?

    weak var webView: PluginHitTestWebView?
    private var eventSubscriptionID: UUID?
    private let pluginDirectory: URL

    init(
        plugin: TerminalPlugin,
        surfaceID: String,
        surfaceKind: String,
        hostBridge: TerminalPluginHostBridge,
        onDragEvent: ((String, [String: Any]) -> Void)? = nil,
        onInteractiveFocusChange: ((Bool) -> Void)? = nil,
        onContextMenuRequest: (() -> NSMenu?)? = nil,
        onHitRegionsChange: (([CGRect]) -> Void)? = nil
    ) {
        self.plugin = plugin
        self.surfaceID = surfaceID
        self.surfaceKind = surfaceKind
        self.hostBridge = hostBridge
        self.onDragEvent = onDragEvent
        self.onInteractiveFocusChange = onInteractiveFocusChange
        self.onContextMenuRequest = onContextMenuRequest
        self.onHitRegionsChange = onHitRegionsChange
        self.pluginDirectory = plugin.directory.standardizedFileURL
        super.init()
    }

    func makeWebView(
        htmlURL: URL,
        skin: TerminalVisualSkin,
        hitTestRegionsEnabled: Bool
    ) -> PluginHitTestWebView {
        let controller = WKUserContentController()
        controller.add(self, name: "musetermSurface")

        let skinJSON = Self.jsonObjectString(PluginSkinTokens.dictionary(for: skin))
        let cssBlock = Self.jsonString(PluginSkinTokens.cssVariablesBlock(for: skin))
        let locale = Locale.preferredLanguages.first ?? "zh-Hans"

        let bridgeScript = """
        (function() {
          const pending = new Map();
          const listeners = [];
          let nextId = 1;

          function applySkinCSS(cssText) {
            let el = document.getElementById("museterm-skin-tokens");
            if (!el) {
              el = document.createElement("style");
              el.id = "museterm-skin-tokens";
              (document.head || document.documentElement).appendChild(el);
            }
            el.textContent = cssText;
          }

          window.museterm = {
            pluginId: \(Self.jsonString(plugin.id)),
            surfaceId: \(Self.jsonString(surfaceID)),
            surfaceKind: \(Self.jsonString(surfaceKind)),
            locale: \(Self.jsonString(locale)),
            theme: \(Self.jsonString(skin.spec.isDark ? "dark" : "light")),
            skin: \(skinJSON),
            invoke(method, params) {
              return new Promise((resolve, reject) => {
                const id = String(nextId++);
                pending.set(id, { resolve, reject });
                window.webkit.messageHandlers.musetermSurface.postMessage(JSON.stringify({
                  kind: "rpc",
                  id,
                  method,
                  params: params || {}
                }));
              });
            },
            onEvent(cb) {
              if (typeof cb === "function") listeners.push(cb);
              return () => {
                const idx = listeners.indexOf(cb);
                if (idx >= 0) listeners.splice(idx, 1);
              };
            },
            setHitRegions(rects) {
              window.webkit.messageHandlers.musetermSurface.postMessage(JSON.stringify({
                kind: "hitRegions",
                rects: Array.isArray(rects) ? rects : []
              }));
            },
            beginDrag() {
              window.webkit.messageHandlers.musetermSurface.postMessage(JSON.stringify({ kind: "drag", phase: "begin" }));
            },
            dragMove() {
              window.webkit.messageHandlers.musetermSurface.postMessage(JSON.stringify({ kind: "drag", phase: "move" }));
            },
            endDrag() {
              window.webkit.messageHandlers.musetermSurface.postMessage(JSON.stringify({ kind: "drag", phase: "end" }));
            },
            setInteractiveFocus(enabled) {
              window.webkit.messageHandlers.musetermSurface.postMessage(JSON.stringify({ kind: "focus", enabled: Boolean(enabled) }));
            }
          };

          window.__musetermSurfaceReply = function(id, ok, payloadJSON, errorMessage) {
            const entry = pending.get(id);
            if (!entry) return;
            pending.delete(id);
            if (ok) {
              let data = {};
              try { data = JSON.parse(payloadJSON); } catch {}
              entry.resolve(data);
            } else {
              entry.reject(new Error(errorMessage || "Host RPC failed"));
            }
          };

          window.__musetermSurfaceEvent = function(name, payloadJSON, cssText) {
            let payload = {};
            try { payload = JSON.parse(payloadJSON); } catch {}
            if (name === "app.skin.changed" && payload && payload.skin) {
              window.museterm.skin = payload.skin;
              window.museterm.theme = payload.skin.isDark ? "dark" : "light";
              if (cssText) applySkinCSS(cssText);
            }
            for (const cb of listeners.slice()) {
              try { cb(name, payload); } catch {}
            }
          };

          if (document.readyState === "loading") {
            document.addEventListener("DOMContentLoaded", () => applySkinCSS(\(cssBlock)), { once: true });
          } else {
            applySkinCSS(\(cssBlock));
          }
        })();
        """

        controller.addUserScript(WKUserScript(
            source: bridgeScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.websiteDataStore = .nonPersistent()

        let webView = PluginHitTestWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        if #available(macOS 12.0, *) {
            webView.underPageBackgroundColor = .clear
        }
        webView.wantsLayer = true
        webView.layer?.backgroundColor = NSColor.clear.cgColor
        webView.layer?.isOpaque = false
        webView.hitTestRegionsEnabled = hitTestRegionsEnabled
        webView.contextMenuProvider = onContextMenuRequest
        self.webView = webView

        subscribeEvents()
        webView.loadFileURL(htmlURL, allowingReadAccessTo: pluginDirectory)
        return webView
    }

    func teardown() {
        if let id = eventSubscriptionID {
            PluginUIEventBus.shared.unsubscribe(id)
            eventSubscriptionID = nil
        }
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "musetermSurface")
        webView?.navigationDelegate = nil
        webView = nil
    }

    private func subscribeEvents() {
        if let id = eventSubscriptionID {
            PluginUIEventBus.shared.unsubscribe(id)
        }
        eventSubscriptionID = PluginUIEventBus.shared.subscribe { [weak self] event in
            guard let self, let webView = self.webView else { return }
            let nameJS = Self.jsonString(event.name)
            let payloadJS = Self.jsonString(Self.jsonObjectString(event.payload))
            var cssJS = "null"
            if event.name == "app.skin.changed",
               let skin = self.hostBridge.preferences?.skin {
                cssJS = Self.jsonString(PluginSkinTokens.cssVariablesBlock(for: skin))
            }
            let js = "window.__musetermSurfaceEvent && window.__musetermSurfaceEvent(\(nameJS), \(payloadJS), \(cssJS));"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == "musetermSurface", let body = message.body as? String else { return }
        Task { @MainActor [weak self] in
            await self?.handleRawMessage(body)
        }
    }

    static func parseHitRegions(from rawRects: [[String: Any]]) -> [CGRect] {
        rawRects.compactMap { item in
            guard let x = doubleValue(item["x"]),
                  let y = doubleValue(item["y"]),
                  let w = doubleValue(item["width"]),
                  let h = doubleValue(item["height"]),
                  w > 0, h > 0 else { return nil }
            return CGRect(x: x, y: y, width: w, height: h)
        }
    }

    func handleRawMessage(_ jsonText: String) async {
        guard let data = jsonText.data(using: .utf8),
              let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = envelope["kind"] as? String else { return }

        switch kind {
        case "hitRegions":
            guard let rawRects = envelope["rects"] as? [[String: Any]] else { return }
            let parsed = Self.parseHitRegions(from: rawRects)
            webView?.hitRegions = parsed
            onHitRegionsChange?(parsed)

        case "drag":
            let phase = (envelope["phase"] as? String) ?? ""
            onDragEvent?(phase, envelope)

        case "focus":
            let enabled = (envelope["enabled"] as? Bool) ?? false
            onInteractiveFocusChange?(enabled)

        case "rpc":
            guard let id = envelope["id"] as? String,
                  let method = envelope["method"] as? String else { return }
            let params = (envelope["params"] as? [String: Any]) ?? [:]
            do {
                let result = try await hostBridge.handleRPC(
                    method: method,
                    params: params,
                    plugin: plugin,
                    session: nil
                )
                let resultJSON = Self.jsonObjectString(result)
                deliverReply(id: id, ok: true, payloadJSON: resultJSON, errorMessage: nil)
            } catch {
                deliverReply(id: id, ok: false, payloadJSON: "{}", errorMessage: error.localizedDescription)
            }

        default:
            break
        }
    }

    private func deliverReply(id: String, ok: Bool, payloadJSON: String, errorMessage: String?) {
        let idJS = Self.jsonString(id)
        let payloadJS = Self.jsonString(payloadJSON)
        let errJS = errorMessage.map(Self.jsonString) ?? "null"
        let js = "window.__musetermSurfaceReply && window.__musetermSurfaceReply(\(idJS), \(ok ? "true" : "false"), \(payloadJS), \(errJS));"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    nonisolated func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let targetPath = url.standardizedFileURL.path
        let allowedRoot = pluginDirectory.path
        if url.isFileURL && (targetPath == allowedRoot || targetPath.hasPrefix(allowedRoot + "/")) {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
    }

    nonisolated func webView(
        _ webView: WKWebView,
        didStartProvisionalNavigation navigation: WKNavigation!
    ) {
        Task { @MainActor [weak self] in
            guard let self, let hitView = self.webView, hitView.hitTestRegionsEnabled else { return }
            hitView.hitRegions = []
            self.onHitRegionsChange?([])
        }
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let number = any as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let value = number.doubleValue
            return value.isFinite ? value : nil
        }
        return nil
    }

    static func jsonString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return "\"\"" }
        return text
    }

    static func jsonObjectString(_ dict: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}
