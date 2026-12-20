import SwiftUI
import WebKit
import OSLog

private let otLog = Logger(subsystem: "com.otmanager.control", category: "WebView")

/// Vite 관제 UI를 WKWebView로 띄웁니다.
/// 우선 `http://127.0.0.1` 임베디드 서버(MapLibre·ESM 안정). 실패 시 `otmanager://` 폴백.
struct ControlWebView: UIViewRepresentable {
  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.preferences.javaScriptCanOpenWindowsAutomatically = false
    config.defaultWebpagePreferences.allowsContentJavaScript = true
    // MapLibre WebGL
    if config.preferences.responds(to: Selector(("setElementFullscreenEnabled:"))) {
      // no-op; keep defaults
    }

    if let handler = LocalWebSchemeHandler() {
      config.setURLSchemeHandler(handler, forURLScheme: LocalWebSchemeHandler.scheme)
      context.coordinator.schemeHandler = handler
    }

    let ucc = config.userContentController
    ucc.add(context.coordinator, name: "otConsole")
    ucc.addUserScript(WKUserScript(
      source: Self.consoleBridgeScript,
      injectionTime: .atDocumentStart,
      forMainFrameOnly: false
    ))
    if let script = Self.supabaseInjectionScript() {
      ucc.addUserScript(WKUserScript(
        source: script,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
      ))
    }

    let webView = WKWebView(frame: .zero, configuration: config)
    webView.navigationDelegate = context.coordinator
    webView.scrollView.bounces = false
    webView.isOpaque = true
    webView.backgroundColor = UIColor(red: 0.027, green: 0.043, blue: 0.078, alpha: 1)
    #if targetEnvironment(macCatalyst)
    webView.allowsBackForwardNavigationGestures = true
    #endif

    context.coordinator.loadBundledUI(into: webView)
    return webView
  }

  func updateUIView(_ uiView: WKWebView, context: Context) {}

  static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
    uiView.configuration.userContentController.removeScriptMessageHandler(forName: "otConsole")
  }

  private static let consoleBridgeScript = """
  (function(){
    function send(level, args) {
      try {
        var msg = Array.prototype.map.call(args, function(a){
          try { return typeof a === 'string' ? a : JSON.stringify(a); }
          catch (e) { return String(a); }
        }).join(' ');
        window.webkit.messageHandlers.otConsole.postMessage({ level: level, message: msg });
      } catch (e) {}
    }
    ['log','info','warn','error'].forEach(function(level){
      var orig = console[level];
      console[level] = function(){
        send(level, arguments);
        if (orig) orig.apply(console, arguments);
      };
    });
    window.addEventListener('error', function(e){
      send('error', [e.message, e.filename, e.lineno]);
    });
    window.addEventListener('unhandledrejection', function(e){
      send('error', ['unhandledrejection', String(e.reason)]);
    });
  })();
  """

  private static func supabaseInjectionScript() -> String? {
    let info = Bundle.main.infoDictionary ?? [:]
    let url = (info["SUPABASE_URL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let key = (info["SUPABASE_ANON_KEY"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !url.isEmpty, !key.isEmpty, !url.hasPrefix("$(") else { return nil }

    func escape(_ s: String) -> String {
      s
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "'", with: "\\'")
        .replacingOccurrences(of: "\n", with: "\\n")
        .replacingOccurrences(of: "\r", with: "")
    }

    let u = escape(url)
    let k = escape(key)
    return """
    (function(){
      try {
        window.SUPABASE_URL = '\(u)';
        window.SUPABASE_ANON_KEY = '\(k)';
      } catch (e) {}
    })();
    """
  }

  final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    var schemeHandler: LocalWebSchemeHandler?

    func loadBundledUI(into webView: WKWebView) {
      guard let webRoot = Bundle.main.url(forResource: "WebDist", withExtension: nil) else {
        showMissingBundle(in: webView)
        return
      }

      // 1) localhost 서버 (MapLibre·워커·타일에 가장 안전)
      if let base = EmbeddedWebServer.shared.start(root: webRoot) {
        let index = base.appendingPathComponent("index.html")
        otLog.info("로드(localhost): \(index.absoluteString, privacy: .public)")
        NSLog("[OTManager] load %@", index.absoluteString)
        webView.load(URLRequest(url: index))
        return
      }

      // 2) 커스텀 스킴 폴백
      if schemeHandler != nil {
        let url = LocalWebSchemeHandler.indexRequestURL
        otLog.warning("localhost 실패 — 스킴 폴백 \(url.absoluteString, privacy: .public)")
        NSLog("[OTManager] fallback scheme %@", url.absoluteString)
        webView.load(URLRequest(url: url))
        return
      }

      showMissingBundle(in: webView)
    }

    private func showMissingBundle(in webView: WKWebView) {
      webView.loadHTMLString(
        """
        <!doctype html><meta charset="utf-8">
        <body style="font-family:-apple-system;padding:2rem;background:#070b14;color:#e8eef8">
        <h1>OT Manager</h1>
        <p>WebDist 가 없거나 로컬 서버를 시작하지 못했습니다.</p>
        </body>
        """,
        baseURL: nil
      )
    }

    func userContentController(
      _ userContentController: WKUserContentController,
      didReceive message: WKScriptMessage
    ) {
      guard message.name == "otConsole" else { return }
      guard let body = message.body as? [String: Any] else { return }
      let level = (body["level"] as? String) ?? "log"
      let text = (body["message"] as? String) ?? ""
      switch level {
      case "error": otLog.error("JS: \(text, privacy: .public)")
      case "warn": otLog.warning("JS: \(text, privacy: .public)")
      default: otLog.info("JS: \(text, privacy: .public)")
      }
      NSLog("[OTManager JS %@] %@", level, text)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
      NSLog("[OTManager] navigation fail: %@", error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
      NSLog("[OTManager] provisional fail: %@", error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      NSLog("[OTManager] navigation finish: %@", webView.url?.absoluteString ?? "-")
      let js = """
      (function(){
        var root = document.getElementById('root');
        var kids = root ? root.childElementCount : -1;
        var app = document.querySelector('.ot-app');
        var canvas = document.querySelector('canvas.maplibregl-canvas, .maplibregl-canvas');
        var gl = false;
        try {
          var c = document.createElement('canvas');
          gl = !!(c.getContext('webgl2') || c.getContext('webgl'));
        } catch (e) {}
        return JSON.stringify({
          url: location.href,
          kids: kids,
          hasApp: !!app,
          hasCanvas: !!canvas,
          webgl: gl,
          bg: getComputedStyle(document.body).backgroundColor
        });
      })();
      """
      webView.evaluateJavaScript(js) { result, error in
        if let error {
          NSLog("[OTManager] diag error: %@", error.localizedDescription)
          return
        }
        NSLog("[OTManager] diag: %@", String(describing: result))
      }
    }

    func webView(
      _ webView: WKWebView,
      decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      guard let url = navigationAction.request.url else {
        decisionHandler(.cancel)
        return
      }
      let scheme = url.scheme?.lowercased() ?? ""
      if scheme == "http" || scheme == "https"
        || scheme == LocalWebSchemeHandler.scheme
        || url.isFileURL || scheme == "about" || scheme == "blob" {
        if (scheme == "http" || scheme == "https")
          && navigationAction.navigationType == .linkActivated
          && url.host != "127.0.0.1" && url.host != "localhost" {
          UIApplication.shared.open(url)
          decisionHandler(.cancel)
          return
        }
        decisionHandler(.allow)
        return
      }
      decisionHandler(.cancel)
    }
  }
}
