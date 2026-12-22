import Foundation
import WebKit

final class WallpaperSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "wallpaper"
    static let host = "local"

    private let lock = NSLock()
    private var rootDirectory: URL?
    private var defaultEntryFile: String = "index.html"
    private var stoppedTasks: Set<ObjectIdentifier> = []

    func configure(rootDirectory: URL, entryFile: String) {
        lock.lock()
        self.rootDirectory = rootDirectory.standardizedFileURL
        self.defaultEntryFile = entryFile
        lock.unlock()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        lock.lock()
        stoppedTasks.remove(taskID)
        let currentRoot = rootDirectory
        let entry = defaultEntryFile
        lock.unlock()

        guard let rootDir = currentRoot, let requestURL = urlSchemeTask.request.url else {
            failTask(urlSchemeTask, taskID: taskID, code: 404, message: "Scene root not configured")
            return
        }

        if urlSchemeTask.request.httpMethod?.uppercased() == "OPTIONS" {
            let headers: [String: String] = [
                "Access-Control-Allow-Origin": "*",
                "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
                "Access-Control-Allow-Headers": "*",
                "Content-Length": "0"
            ]
            if let response = HTTPURLResponse(
                url: requestURL,
                statusCode: 204,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) {
                finishTask(urlSchemeTask, taskID: taskID, response: response, data: Data())
            }
            return
        }

        var relativePath = requestURL.path
        if relativePath.hasPrefix("/") {
            relativePath.removeFirst()
        }
        if relativePath.isEmpty {
            relativePath = entry
        }

        let decodedPath = relativePath.removingPercentEncoding ?? relativePath
        var candidateURL = rootDir.appendingPathComponent(decodedPath).standardizedFileURL

        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: candidateURL.path, isDirectory: &isDir), isDir.boolValue {
            candidateURL = candidateURL.appendingPathComponent("index.html").standardizedFileURL
        }

        let rootPath = rootDir.path.hasSuffix("/") ? rootDir.path : rootDir.path + "/"
        guard candidateURL.path.hasPrefix(rootPath) || candidateURL.path == rootDir.path else {
            failTask(urlSchemeTask, taskID: taskID, code: 403, message: "Forbidden path")
            return
        }

        guard FileManager.default.fileExists(atPath: candidateURL.path) else {
            failTask(urlSchemeTask, taskID: taskID, code: 404, message: "Not found: \(decodedPath)")
            return
        }

        do {
            let fileData = try Data(contentsOf: candidateURL, options: .mappedIfSafe)
            let mimeType = Self.mimeType(for: candidateURL.pathExtension.lowercased())

            if let rangeHeader = urlSchemeTask.request.value(forHTTPHeaderField: "Range"),
               let byteRange = Self.parseRangeHeader(rangeHeader, totalLength: fileData.count) {
                let slice = fileData.subdata(in: byteRange.lowerBound..<(byteRange.upperBound + 1))
                let headers: [String: String] = [
                    "Content-Type": mimeType,
                    "Content-Length": String(slice.count),
                    "Content-Range": "bytes \(byteRange.lowerBound)-\(byteRange.upperBound)/\(fileData.count)",
                    "Accept-Ranges": "bytes",
                    "Access-Control-Allow-Origin": "*",
                    "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
                    "Access-Control-Allow-Headers": "*",
                    "Cache-Control": "no-cache"
                ]
                if let response = HTTPURLResponse(
                    url: requestURL,
                    statusCode: 206,
                    httpVersion: "HTTP/1.1",
                    headerFields: headers
                ) {
                    finishTask(urlSchemeTask, taskID: taskID, response: response, data: slice)
                }
                return
            }

            let headers: [String: String] = [
                "Content-Type": mimeType,
                "Content-Length": String(fileData.count),
                "Accept-Ranges": "bytes",
                "Access-Control-Allow-Origin": "*",
                "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
                "Access-Control-Allow-Headers": "*",
                "Cache-Control": "no-cache"
            ]

            if let response = HTTPURLResponse(
                url: requestURL,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) {
                finishTask(urlSchemeTask, taskID: taskID, response: response, data: fileData)
            }
        } catch {
            failTask(urlSchemeTask, taskID: taskID, code: 500, message: error.localizedDescription)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        lock.lock()
        stoppedTasks.insert(taskID)
        lock.unlock()
    }

    private func isStopped(_ taskID: ObjectIdentifier) -> Bool {
        lock.lock()
        let stopped = stoppedTasks.contains(taskID)
        lock.unlock()
        return stopped
    }

    private func finishTask(
        _ task: WKURLSchemeTask,
        taskID: ObjectIdentifier,
        response: HTTPURLResponse,
        data: Data
    ) {
        guard !isStopped(taskID) else { return }
        task.didReceive(response)
        guard !isStopped(taskID) else { return }
        if !data.isEmpty {
            task.didReceive(data)
        }
        guard !isStopped(taskID) else { return }
        task.didFinish()
    }

    private func failTask(_ task: WKURLSchemeTask, taskID: ObjectIdentifier, code: Int, message: String) {
        guard !isStopped(taskID) else { return }
        if let url = task.request.url,
           let response = HTTPURLResponse(
               url: url,
               statusCode: code,
               httpVersion: "HTTP/1.1",
               headerFields: [
                   "Content-Type": "text/plain; charset=utf-8",
                   "Access-Control-Allow-Origin": "*"
               ]
           ) {
            finishTask(task, taskID: taskID, response: response, data: Data(message.utf8))
        } else {
            let err = NSError(domain: "WallE.SchemeHandler", code: code, userInfo: [NSLocalizedDescriptionKey: message])
            task.didFailWithError(err)
        }
    }

    private static func parseRangeHeader(_ header: String, totalLength: Int) -> ClosedRange<Int>? {
        guard totalLength > 0, header.hasPrefix("bytes=") else { return nil }
        let spec = header.dropFirst("bytes=".count).split(separator: ",").first?.trimmingCharacters(in: .whitespaces)
        guard let spec else { return nil }
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }

        let startStr = String(parts[0])
        let endStr = String(parts[1])

        if startStr.isEmpty, let suffixLen = Int(endStr), suffixLen > 0 {
            let start = max(0, totalLength - suffixLen)
            return start...(totalLength - 1)
        }

        guard let start = Int(startStr), start >= 0, start < totalLength else { return nil }
        let end: Int
        if endStr.isEmpty {
            end = totalLength - 1
        } else if let parsedEnd = Int(endStr) {
            end = min(parsedEnd, totalLength - 1)
        } else {
            return nil
        }

        guard start <= end else { return nil }
        return start...end
    }

    static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "map": return "application/json; charset=utf-8"
        case "wasm": return "application/wasm"
        case "glb": return "model/gltf-binary"
        case "gltf": return "model/gltf+json"
        case "glsl", "vert", "frag", "vs", "fs": return "text/plain; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "mp4", "m4v": return "video/mp4"
        case "webm": return "video/webm"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "ogg": return "audio/ogg"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "bin": return "application/octet-stream"
        default: return "application/octet-stream"
        }
    }
}
