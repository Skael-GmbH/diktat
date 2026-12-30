import Foundation
import os

/// Das schnelle Sprachmodell auf dem Mac (Cohere Transcribe 2.0 Nano), als eigener Prozess, siehe ohr/. Gemessen an 97 echten Abschnitten: 0,07 bis
/// 0,2 s statt 0,7 bis 1,2 s ueber die Cloud, 4 % der Woerter anders, davon viele besser. Es bleibt geladen (190 MB, im Leerlauf ohne Rechenzeit).
/// Stuerzt es ab oder haengt es, merkt man davon nichts ausser der alten Wartezeit.
public final class Ear: @unchecked Sendable {
    static let source = URL(string: "https://github.com/Skael-GmbH/diktat/releases/download/ohr-1/ohr.zip")!
    static let sha256 = "8b2004904f2d145d4bc06298e78143d7a9c423583676400ddfe3ab299d53cd82"
    static let folder = ProcessInfo.processInfo.environment["DIKTAT_OHR"].map { URL(fileURLWithPath: $0) } ?? Paths.model.deletingLastPathComponent().appendingPathComponent("ohr-1")
    public static var installed: Bool { FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent("ohr").path) }

    public init() {}
    private let queue = DispatchQueue(label: "ohr", qos: .userInteractive)    // einer nach dem anderen
    private let state = OSAllocatedUnfairLock(initialState: (ready: false, failures: 0))
    private var process: Process?, pipes: (into: FileHandle, out: FileHandle)?

    /// Geladen und gesund. Beim allerersten Mal rechnet macOS das Modell um, das dauert bis zu 20 s.
    public var ready: Bool { state.withLock { $0.ready } }

    /// Beim Start und bei jedem Fn: Lief es nicht mehr, ist es zurueck, bis der Satz gesprochen ist.
    public func warm() {
        guard Self.installed, state.withLock({ !$0.ready && $0.failures < 3 }) else { return }
        queue.async { try? self.start() }
    }

    /// `patient`: lieber auf das Laden warten als aufgeben, wenn es sonst keinen Weg gibt. Wer abbricht, wartet nicht mehr, das Modell rechnet zu Ende.
    public func hear(_ pcm: Data, limit: Double, patient: Bool = false) async throws -> String {
        let waiting = OSAllocatedUnfairLock<CheckedContinuation<String, Error>?>(initialState: nil)
        @Sendable func finish(_ result: Result<String, Error>) { waiting.withLock { w in defer { w = nil }; return w }?.resume(with: result) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                waiting.withLock { $0 = done }
                if Task.isCancelled { return finish(.failure(CancellationError())) }
                queue.async {
                    guard waiting.withLock({ $0 != nil }) else { return }    // schon abgebrochen, waehrend ein anderer Abschnitt dran war
                    finish(Result {
                        if patient { try self.start() } else if !self.ready { throw TranscriberError(reason: "noch nicht geladen") }
                        let text = try self.within(limit) { out in
                            try self.pipes?.into.write(contentsOf: withUnsafeBytes(of: UInt32(pcm.count)) { Data($0) } + pcm)
                            return try Self.receive(out)
                        }
                        self.state.withLock { $0.failures = 0 }    // erst eine Antwort heisst gesund, nicht schon das Laden
                        return text
                    })
                }
            }
        } onCancel: { finish(.failure(CancellationError())) }
    }

    private func start() throws {
        if ready { return }
        let p = Process(), into = Pipe(), out = Pipe()
        p.executableURL = Self.folder.appendingPathComponent("ohr")
        p.standardInput = into; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        p.qualityOfService = .userInteractive
        p.terminationHandler = { [weak self] p in self?.queue.async { if self?.process === p { self?.state.withLock { $0.ready = false } } } }
        try p.run()
        _ = fcntl(into.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)    // sonst risse ein Absturz dort Diktat mit
        process = p; pipes = (into.fileHandleForWriting, out.fileHandleForReading)
        let began = Date()
        _ = try within(120, Self.receive)
        state.withLock { $0.ready = true }
        Log.write(String(format: "Mac-Modell bereit nach %.1f s", -began.timeIntervalSinceNow))
    }

    /// Haengt es, wird es beendet: Dann endet auch das Lesen.
    private func within(_ limit: Double, _ work: (FileHandle) throws -> String) throws -> String {
        guard let process, let pipes else { throw TranscriberError(reason: "laeuft nicht") }
        let stop = DispatchWorkItem { kill(process.processIdentifier, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: stop); defer { stop.cancel() }
        do {
            return try work(pipes.out)
        } catch {
            let failures = state.withLock { s in s.ready = false; s.failures += 1; return s.failures }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            Log.write("Mac-Modell: \(error.localizedDescription)\(failures < 3 ? "" : ", bleibt bis zum naechsten Start aus")")
            warm()    // gleich zurueck, nicht erst beim naechsten Fn
            throw error
        }
    }

    private static func receive(_ out: FileHandle) throws -> String {
        func read(_ n: Int) throws -> Data {
            var data = Data()
            while data.count < n {
                guard let more = try out.read(upToCount: n - data.count), !more.isEmpty else { throw TranscriberError(reason: "beendet oder zu langsam") }
                data += more
            }
            return data
        }
        let n = try read(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard n < 1 << 20 else { throw TranscriberError(reason: "konnte den Abschnitt nicht lesen") }
        return String(decoding: try read(Int(n)), as: UTF8.self)
    }

    /// Programm und Modell in einem Paket, geprueft an seiner Pruefsumme.
    public static func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        let zip = folder.appendingPathExtension("zip"), new = folder.appendingPathExtension("neu"), files = FileManager.default
        try await ModelLoader.load(from: source, to: zip, sha: sha256, progress: progress)
        defer { try? files.removeItem(at: zip); try? files.removeItem(at: new) }
        try? files.removeItem(at: new)
        let unpack = Process(); unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); unpack.arguments = ["-x", "-k", zip.path, new.path]
        try unpack.run(); unpack.waitUntilExit()
        guard unpack.terminationStatus == 0 else { throw TranscriberError(reason: "Das Modell ließ sich nicht auspacken") }
        try? files.removeItem(at: folder)
        try files.moveItem(at: new, to: folder)
    }
}
