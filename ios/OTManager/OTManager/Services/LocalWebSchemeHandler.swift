import Foundation
import UniformTypeIdentifiers
import WebKit

/// 번들 `WebDist/` 를 `otmanager://` 스킴으로 서빙.
/// `file://` + Vite `type="module"` 은 WKWebView에서 ES module CORS로 로드가 막혀 흰 화면이 됨.
final class LocalWebSchemeHandler: NSObject, WKURLSchemeHandler {
  static let scheme = "otmanager"
  static let host = "app"

  private let rootURL: URL

  init?(bundle: Bundle = .main) {
    guard let url = bundle.url(forResource: "WebDist", withExtension: nil) else {
      return nil
    }
    self.rootURL = url
  }

  func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
    guard let requestURL = urlSchemeTask.request.url else {
      urlSchemeTask.didFailWithError(URLError(.badURL))
      return
    }

    let relative = Self.relativePath(from: requestURL)
    let fileURL = rootURL.appendingPathComponent(relative)

    // WebDist 밖으로 나가지 못하게
    let rootPath = rootURL.standardizedFileURL.path
    let filePath = fileURL.standardizedFileURL.path
    guard filePath.hasPrefix(rootPath), FileManager.default.fileExists(atPath: filePath) else {
      NSLog("[OTManager] WebDist 없음: %@", relative)
      urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
      return
    }

    do {
      let data = try Data(contentsOf: fileURL)
      let mime = Self.mimeType(for: fileURL)
      let response = HTTPURLResponse(
        url: requestURL,
        statusCode: 200,
        httpVersion: "HTTP/1.1",
        headerFields: [
          "Content-Type": mime,
          "Content-Length": "\(data.count)",
          "Cache-Control": "no-cache",
          // crossorigin 스크립트/모듈용
          "Access-Control-Allow-Origin": "*",
        ]
      )!
      urlSchemeTask.didReceive(response)
      urlSchemeTask.didReceive(data)
      urlSchemeTask.didFinish()
    } catch {
      NSLog("[OTManager] WebDist 읽기 실패: %@ — %@", relative, error.localizedDescription)
      urlSchemeTask.didFailWithError(error)
    }
  }

  func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

  static var indexRequestURL: URL {
    URL(string: "\(scheme)://\(host)/index.html")!
  }

  private static func relativePath(from url: URL) -> String {
    var path = url.path
    if path.hasPrefix("/") { path.removeFirst() }
    if path.isEmpty { return "index.html" }
    // percent-encoding 해제
    return path.removingPercentEncoding ?? path
  }

  private static func mimeType(for fileURL: URL) -> String {
    let ext = fileURL.pathExtension.lowercased()
    switch ext {
    case "html", "htm": return "text/html; charset=utf-8"
    case "js", "mjs": return "text/javascript; charset=utf-8"
    case "css": return "text/css; charset=utf-8"
    case "svg": return "image/svg+xml"
    case "png": return "image/png"
    case "jpg", "jpeg": return "image/jpeg"
    case "webp": return "image/webp"
    case "json": return "application/json"
    case "wasm": return "application/wasm"
    case "map": return "application/json"
    default:
      if let ut = UTType(filenameExtension: ext), let mime = ut.preferredMIMEType {
        return mime
      }
      return "application/octet-stream"
    }
  }
}
