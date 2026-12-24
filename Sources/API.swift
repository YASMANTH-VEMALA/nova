import SwiftUI
import PDFKit

/// Loose JSON value, so a field the server sends as number or string never breaks decoding.
struct J: Identifiable, @unchecked Sendable {
    let raw: Any?
    init(_ raw: Any?) { self.raw = raw is NSNull ? nil : raw }
    subscript(_ key: String) -> J { J((raw as? [String: Any])?[key]) }
    var str: String {
        if let s = raw as? String { return s }
        if let n = raw as? NSNumber { return n.stringValue }
        return ""
    }
    var int: Int { (raw as? NSNumber)?.intValue ?? Int(str) ?? 0 }
    var num: Double { (raw as? NSNumber)?.doubleValue ?? Double(str) ?? 0 }
    var bool: Bool { (raw as? NSNumber)?.boolValue ?? false }
    var arr: [J] { (raw as? [Any])?.map { J($0) } ?? [] }
    var dict: [String: Any] { raw as? [String: Any] ?? [:] }
    var exists: Bool { raw != nil }
    var id: String {
        let own = self["id"].str
        return own.isEmpty ? String(describing: raw) : own
    }
}

struct APIError: LocalizedError {
    let message: String
    let status: Int
    let code: String
    var errorDescription: String? { message }
}

@MainActor @Observable
final class Store {
    var server = UserDefaults.standard.string(forKey: "server") ?? ""
    var status = J(nil)
    var people: [J] = []
    var stamps: [String: String] = [:]
    var toast = ""
    var problem = ""

    var ready: Bool {
        status["configured"].bool && status["unlocked"].bool && !status["hard_locked"].bool && status["system"].str == "running"
    }

    func setServer(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.isEmpty && !s.contains("://") { s = "https://" + s }
        if !s.isEmpty && !s.hasPrefix("https://") { problem = "Use an https address."; return }
        server = s
        status = J(nil)
        UserDefaults.standard.set(s, forKey: "server")
    }

    func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) throws -> URLRequest {
        guard let url = URL(string: server + path) else { throw APIError(message: "Bad server address", status: 0, code: "") }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        r.httpMethod = method
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    @discardableResult
    func send(_ r: URLRequest, signal: Bool = true) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if signal && (code == 401 || code == 423) { await refreshStatus() }
        if code >= 300 {
            let j = J(try? JSONSerialization.jsonObject(with: data))
            let text = j["error"].str
            throw APIError(message: text.isEmpty ? "Request failed (\(code))" : text, status: code, code: j["code"].str)
        }
        return data
    }

    @discardableResult
    func api(_ path: String, _ method: String = "GET", _ body: [String: Any]? = nil, signal: Bool = true) async throws -> J {
        let data = try await send(try request(path, method: method, body: body), signal: signal)
        return J(try? JSONSerialization.jsonObject(with: data))
    }

    /// Runs a call and shows the error as a message. Returns nil if it failed.
    @discardableResult
    func run(_ path: String, _ method: String = "GET", _ body: [String: Any]? = nil) async -> J? {
        do { return try await api(path, method, body) }
        catch is CancellationError { return nil }
        catch let e as URLError where e.code == .cancelled { return nil }
        catch { problem = error.localizedDescription; return nil }
    }

    /// multipart/form-data upload used by Documents.
    func upload(fields: [String: String], file: (name: String, data: Data)? = nil) async throws -> J {
        let boundary = "nova-\(UUID().uuidString)"
        var r = try request("/api/documents", method: "POST")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        for (key, value) in fields {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n")
        }
        if let file {
            let safe = file.name.replacingOccurrences(of: "\"", with: "'")
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\nContent-Type: application/octet-stream\r\n\r\n")
            body.append(file.data)
            add("\r\n")
        }
        add("--\(boundary)--\r\n")
        r.httpBody = body
        let data = try await send(r)
        return J(try? JSONSerialization.jsonObject(with: data))
    }

    func refreshStatus() async {
        guard !server.isEmpty else { return }
        do { status = try await api("/api/auth/status", signal: false) }
        catch { problem = error.localizedDescription }
    }

    func refreshPeople() async {
        if let r = await run("/api/people") { people = r["people"].arr }
    }

    /// Picks up changes made elsewhere (Shortcut, another device, the AI).
    func poll() async {
        while !Task.isCancelled {
            if ready, let r = try? await api("/api/live") {
                let next = r.dict.mapValues { J($0).str }
                if next != stamps { stamps = next }
            }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    func say(_ text: String) {
        toast = text
        Task { try? await Task.sleep(for: .seconds(1.8)); if toast == text { toast = "" } }
    }

    func copy(_ text: String) {
        UIPasteboard.general.string = text
        say("Copied")
    }
}

func jpegDataURL(_ image: UIImage, maxSide: CGFloat = 1400, quality: CGFloat = 0.8) -> String? {
    let scale = min(1, maxSide / max(image.size.width, image.size.height))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    return small.jpegData(compressionQuality: quality).map { "data:image/jpeg;base64," + $0.base64EncodedString() }
}

func imageFrom(dataURL: String) -> UIImage? {
    guard let comma = dataURL.firstIndex(of: ","), let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])) else { return nil }
    return UIImage(data: data)
}

/// Reads a PDF or text file picked in Files.
func readDocument(_ url: URL) throws -> (text: String, pages: Int, data: Data) {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    let data = try Data(contentsOf: url)
    if url.pathExtension.lowercased() == "pdf" {
        let pdf = PDFDocument(data: data)
        return (pdf?.string ?? "", pdf?.pageCount ?? 0, data)
    }
    return (String(decoding: data, as: UTF8.self), 0, data)
}

func niceDate(_ s: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    guard let d = f.date(from: s) else { return "No date" }
    if Calendar.current.isDateInToday(d) { return "Today" }
    if Calendar.current.isDateInTomorrow(d) { return "Tomorrow" }
    if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
    return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
}

func whenText(_ iso: String) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard let d = f.date(from: iso) else { return "" }
    return d.formatted(.dateTime.day().month(.abbreviated).hour().minute())
}
