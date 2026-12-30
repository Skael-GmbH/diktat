import CryptoKit
import Foundation

/// Laedt eine grosse Datei. Sie kommt erst an ihren Platz, wenn die Pruefsumme stimmt.
public enum ModelLoader {
    public static func load(from url: URL, to target: URL, sha: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let session = URLSession(configuration: .ephemeral); defer { session.finishTasksAndInvalidate() }
        let file: URL = try await withCheckedThrowingContinuation { done in
            let part = target.appendingPathExtension("teil")
            let task = session.downloadTask(with: url) { temp, response, error in
                do {
                    guard let temp, error == nil, (response as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? true else { throw error ?? TranscriberError(reason: "Laden abgebrochen") }
                    try? FileManager.default.removeItem(at: part)
                    try FileManager.default.moveItem(at: temp, to: part)    // die Vorlage verschwindet nach diesem Block
                    done.resume(returning: part)
                } catch { done.resume(throwing: error) }
            }
            var last = 0.0
            let watch = task.progress.observe(\.fractionCompleted) { p, _ in
                if p.fractionCompleted - last >= 0.01 { last = p.fractionCompleted; progress(last) }
            }
            objc_setAssociatedObject(task, "watch", watch, .OBJC_ASSOCIATION_RETAIN)
            task.resume()
        }
        let handle = try FileHandle(forReadingFrom: file); defer { try? handle.close() }
        var hash = SHA256()
        while let block = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !block.isEmpty { hash.update(data: block) }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha else {
            try? FileManager.default.removeItem(at: file)
            throw TranscriberError(reason: "Die geladene Datei ist beschädigt. Versuch es nochmal.")
        }
        _ = try FileManager.default.replaceItemAt(target, withItemAt: file)
    }
}
