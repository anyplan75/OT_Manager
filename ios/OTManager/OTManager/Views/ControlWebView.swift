import SwiftUI
import WebKit

/// Vite 관제 UI(`WebDist/`)를 WKWebView로 띄웁니다.
/// Supabase 키는 Info.plist → `window.SUPABASE_*` 로 주입(웹 `src/lib/supabase.ts`가 읽음).
struct ControlWebView: UIViewRepresentable {
  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.preferences.javaScriptCanOpenWindowsAutomatically = false
    config.defaultWebpagePreferences.allowsContentJavaScript = true

    if let script = Self.supabaseInjectionScript() {
      let userScript = WKUserScript(
        source: script,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
      )
      config.userContentController.addUserScript(userScript)
    }

    let webView = WKWebView(frame: .zero, configuration: config)
    webView.navigationDelegate = context.coordinator
    webView.scrollView.bounces = false
    webView.isOpaque = false
    webView.backgroundColor = .systemBackground
    #if targetEnvironment(macCatalyst)
    webView.allowsBackForwardNavigationGestures = true
    #endif

    context.coordinator.loadBundledUI(into: webView)
    return webView
  }

  func updateUIView(_ uiView: WKWebView, context: Context) {}

  /// Secrets → Info.plist 값을 window 에 올려 웹이 읽게 함 (값은 로그에 찍지 않음)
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

  final class Coordinator: NSObject, WKNavigationDelegate {
    func loadBundledUI(into webView: WKWebView) {
      guard let indexURL = Bundle.main.url(
        forResource: "index",
        withExtension: "html",
        subdirectory: "WebDist"
      ) else {
        webView.loadHTMLString(
          """
          <!doctype html><meta charset="utf-8">
          <body style="font-family:-apple-system;padding:2rem;background:#111;color:#eee">
          <h1>OT Manager</h1>
          <p>WebDist/index.html 이 앱 번들에 없습니다. 업로드 스크립트로 Vite 빌드 후 다시 Archive 하세요.</p>
          </body>
          """,
          baseURL: nil
        )
        return
      }
      let folder = indexURL.deletingLastPathComponent()
      webView.loadFileURL(indexURL, allowingReadAccessTo: folder)
    }

    func webView(
      _ webView: WKWebView,
      decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      // 번들 안 파일·같은 오리진만 허용. 외부 링크는 시스템 브라우저
      guard let url = navigationAction.request.url else {
        decisionHandler(.cancel)
        return
      }
      if url.isFileURL || url.scheme == "about" || url.scheme == "blob" {
        decisionHandler(.allow)
        return
      }
      if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
        // 지도 타일·Supabase API는 iframe/XHR이라 여기로 거의 안 옴. 명시적 링크만 외부로
        if navigationAction.navigationType == .linkActivated {
          #if targetEnvironment(macCatalyst)
          UIApplication.shared.open(url)
          #else
          UIApplication.shared.open(url)
          #endif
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
