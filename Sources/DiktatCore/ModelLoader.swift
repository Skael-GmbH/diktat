import CryptoKit
import Foundation

/// Holt das lokale Modell von Hugging Face. Es wird erst benutzt, wenn die Pruefsumme stimmt.
public enum ModelLoader {
    static let source = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-q5_0.bin")!
    static let sha256 = "d75795ecff3f83b5faa89d1900604ad8c780abd5739fae406de19f23ecd98ad1"

    public static func load(from url: URL? = nil, to target: URL? = nil, sha: String? = nil, progress: @escaping @Sendable (Double) -> Void) async throws {
        let target = target ?? Paths.model
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let session = URLSession(configuration: .ephemeral); defer { session.finishTasksAndInvalidate() }
        let file: URL = try await withCheckedThrowingContinuation { done in
            let part = target.appendingPathExtension("teil")
            let task = session.downloadTask(with: url ?? source) { temp, response, error in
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
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha ?? sha256 else {
            try? FileManager.default.removeItem(at: file)
            throw TranscriberError(reason: "Die geladene Datei ist beschädigt. Versuch es nochmal.")
        }
        _ = try FileManager.default.replaceItemAt(target, withItemAt: file)
    }
}
