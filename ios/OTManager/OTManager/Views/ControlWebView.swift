import SwiftUI
import WebKit
import OSLog

private let otLog = Logger(subsystem: "com.otmanager.control", category: "WebView")

/// Vite 관제 UI(`WebDist/`)를 WKWebView로 띄웁니다.
/// `file://` 대신 `otmanager://` 커스텀 스킴으로 서빙(ES module 로드 가능).
/// Supabase 키는 Info.plist → `window.SUPABASE_*` 로 주입.
struct ControlWebView: UIViewRepresentable {
  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.preferences.javaScriptCanOpenWindowsAutomatically = false
    config.defaultWebpagePreferences.allowsContentJavaScript = true

    if let handler = LocalWebSchemeHandler() {
      config.setURLSchemeHandler(handler, forURLScheme: LocalWebSchemeHandler.scheme)
      context.coordinator.schemeHandler = handler
    } else {
      otLog.error("WebDist 폴더를 번들에서 찾지 못함")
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
    webView.backgroundColor = UIColor(red: 0.027, green: 0.043, blue: 0.078, alpha: 1) // --ot-bg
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
      guard schemeHandler != nil else {
        webView.loadHTMLString(
          """
          <!doctype html><meta charset="utf-8">
          <body style="font-family:-apple-system;padding:2rem;background:#070b14;color:#e8eef8">
          <h1>OT Manager</h1>
          <p>WebDist 가 앱 번들에 없습니다. control-sync-webdist 후 다시 Archive 하세요.</p>
          </body>
          """,
          baseURL: nil
        )
        return
      }
      let url = LocalWebSchemeHandler.indexRequestURL
      otLog.info("로드: \(url.absoluteString, privacy: .public)")
      webView.load(URLRequest(url: url))
    }

    func userContentController(
      _ userContentController: WKUserContentController,
      didReceive message: WKScriptMessage
    ) {
      guard message.name == "otConsole" else { return }
      guard let body = message.body as? [String: Any] else {
        otLog.debug("console: \(String(describing: message.body), privacy: .public)")
        return
      }
      let level = (body["level"] as? String) ?? "log"
      let text = (body["message"] as? String) ?? ""
      switch level {
      case "error": otLog.error("JS: \(text, privacy: .public)")
      case "warn": otLog.warning("JS: \(text, privacy: .public)")
      default: otLog.info("JS: \(text, privacy: .public)")
      }
      // 기기 콘솔(Console.app)에서도 보이게
      NSLog("[OTManager JS %@] %@", level, text)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
      otLog.error("navigation fail: \(error.localizedDescription, privacy: .public)")
      NSLog("[OTManager] navigation fail: %@", error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
      otLog.error("provisional fail: \(error.localizedDescription, privacy: .public)")
      NSLog("[OTManager] provisional fail: %@", error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      otLog.info("navigation finish: \(webView.url?.absoluteString ?? "-", privacy: .public)")
      // root 가 비었으면 JS 미실행 감지
      webView.evaluateJavaScript("document.getElementById('root')?.childElementCount ?? -1") { result, error in
        if let error {
          NSLog("[OTManager] root check error: %@", error.localizedDescription)
          return
        }
        NSLog("[OTManager] #root children: %@", String(describing: result))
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
      if scheme == LocalWebSchemeHandler.scheme || url.isFileURL || scheme == "about" || scheme == "blob" {
        decisionHandler(.allow)
        return
      }
      if scheme == "http" || scheme == "https" {
        if navigationAction.navigationType == .linkActivated {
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
