import Foundation
import Network
import UniformTypeIdentifiers

/// 번들 WebDist 를 `http://127.0.0.1:<port>/` 로 서빙.
/// MapLibre 워커·ES module·타일이 커스텀 스킴보다 localhost 에서 안정적임.
final class EmbeddedWebServer {
  static let shared = EmbeddedWebServer()

  private let queue = DispatchQueue(label: "com.otmanager.control.webserver")
  private var listener: NWListener?
  private var rootURL: URL?
  private(set) var port: UInt16?
  private var started = false

  private init() {}

  /// 이미 떠 있으면 기존 baseURL 반환. 실패 시 nil.
  @discardableResult
  func start(root: URL) -> URL? {
    if started, let port {
      return URL(string: "http://127.0.0.1:\(port)/")
    }
    rootURL = root.standardizedFileURL

    do {
      let listener = try NWListener(using: .tcp, on: .any)
      self.listener = listener

      let sem = DispatchSemaphore(value: 0)
      var readyPort: UInt16?

      listener.stateUpdateHandler = { state in
        switch state {
        case .ready:
          if let p = listener.port {
            readyPort = p.rawValue
          }
          sem.signal()
        case .failed(let error):
          NSLog("[OTManager] webserver failed: %@", error.localizedDescription)
          sem.signal()
        default:
          break
        }
      }

      listener.newConnectionHandler = { [weak self] connection in
        self?.accept(connection)
      }

      listener.start(queue: queue)
      _ = sem.wait(timeout: .now() + 3)

      guard let p = readyPort else {
        NSLog("[OTManager] webserver port 없음")
        listener.cancel()
        self.listener = nil
        return nil
      }
      port = p
      started = true
      let url = URL(string: "http://127.0.0.1:\(p)/")!
      NSLog("[OTManager] webserver ready %@", url.absoluteString)
      return url
    } catch {
      NSLog("[OTManager] webserver start error: %@", error.localizedDescription)
      return nil
    }
  }

  private func accept(_ connection: NWConnection) {
    connection.start(queue: queue)
    receive(on: connection, buffer: Data())
  }

  private func receive(on connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
      guard let self else { return }
      if let error {
        NSLog("[OTManager] webserver recv: %@", error.localizedDescription)
        connection.cancel()
        return
      }
      var buf = buffer
      if let data { buf.append(data) }

      if let range = buf.range(of: Data("\r\n\r\n".utf8)) {
        let headerData = buf.subdata(in: buf.startIndex..<range.lowerBound)
        self.respond(to: connection, headerData: headerData)
        return
      }
      if isComplete {
        connection.cancel()
        return
      }
      // 헤더가 더 올 수 있음
      if buf.count > 64 * 1024 {
        connection.cancel()
        return
      }
      self.receive(on: connection, buffer: buf)
    }
  }

  private func respond(to connection: NWConnection, headerData: Data) {
    guard let rootURL,
          let header = String(data: headerData, encoding: .utf8),
          let firstLine = header.split(separator: "\r\n", omittingEmptySubsequences: false).first
    else {
      send(connection, status: 400, contentType: "text/plain", body: Data("Bad Request".utf8))
      return
    }

    let parts = firstLine.split(separator: " ")
    guard parts.count >= 2, parts[0] == "GET" || parts[0] == "HEAD" else {
      send(connection, status: 405, contentType: "text/plain", body: Data("Method Not Allowed".utf8))
      return
    }

    var path = String(parts[1].split(separator: "?").first ?? parts[1])
    if let decoded = path.removingPercentEncoding { path = decoded }
    if path == "/" || path.isEmpty { path = "/index.html" }
    if path.hasPrefix("/") { path.removeFirst() }

    let fileURL = rootURL.appendingPathComponent(path).standardizedFileURL
    let rootPath = rootURL.path
    let filePath = fileURL.path
    guard filePath.hasPrefix(rootPath), FileManager.default.fileExists(atPath: filePath) else {
      NSLog("[OTManager] webserver 404: %@", path)
      send(connection, status: 404, contentType: "text/plain", body: Data("Not Found".utf8))
      return
    }

    do {
      let data = try Data(contentsOf: fileURL)
      let mime = Self.mimeType(for: fileURL)
      if parts[0] == "HEAD" {
        send(connection, status: 200, contentType: mime, body: Data(), contentLength: data.count)
      } else {
        send(connection, status: 200, contentType: mime, body: data)
      }
    } catch {
      send(connection, status: 500, contentType: "text/plain", body: Data("Error".utf8))
    }
  }

  private func send(
    _ connection: NWConnection,
    status: Int,
    contentType: String,
    body: Data,
    contentLength: Int? = nil
  ) {
    let reason: String
    switch status {
    case 200: reason = "OK"
    case 404: reason = "Not Found"
    case 405: reason = "Method Not Allowed"
    case 400: reason = "Bad Request"
    default: reason = "Error"
    }
    let len = contentLength ?? body.count
    var header = "HTTP/1.1 \(status) \(reason)\r\n"
    header += "Content-Type: \(contentType)\r\n"
    header += "Content-Length: \(len)\r\n"
    header += "Connection: close\r\n"
    header += "Cache-Control: no-cache\r\n"
    header += "Access-Control-Allow-Origin: *\r\n"
    header += "\r\n"
    var payload = Data(header.utf8)
    payload.append(body)
    connection.send(content: payload, completion: .contentProcessed { _ in
      connection.cancel()
    })
  }

  private static func mimeType(for fileURL: URL) -> String {
    switch fileURL.pathExtension.lowercased() {
    case "html", "htm": return "text/html; charset=utf-8"
    case "js", "mjs": return "text/javascript; charset=utf-8"
    case "css": return "text/css; charset=utf-8"
    case "svg": return "image/svg+xml"
    case "png": return "image/png"
    case "jpg", "jpeg": return "image/jpeg"
    case "webp": return "image/webp"
    case "json": return "application/json"
    case "wasm": return "application/wasm"
    default:
      if let ut = UTType(filenameExtension: fileURL.pathExtension), let mime = ut.preferredMIMEType {
        return mime
      }
      return "application/octet-stream"
    }
  }
}
