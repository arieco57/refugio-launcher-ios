// Turns the files downloaded from Steam into the ones the iPhone game reads: SFConvert.framework (Python inside the
// app, "StickFight Recomp/ios/convert"). Takes some minutes; if it gets cut, it goes on where it was.
import Foundation

enum Converter {
    private typealias Report = @convention(c) (Int32, UnsafePointer<CChar>?, UnsafeMutableRawPointer?) -> Void
    private typealias Entry = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
                                              UnsafePointer<CChar>, Report, UnsafeMutableRawPointer?, UnsafeMutablePointer<CChar>, Int32) -> Int32

    private final class Listener {
        let progress: @Sendable (Int, String) -> Void
        init(_ progress: @escaping @Sendable (Int, String) -> Void) { self.progress = progress }
    }

    static func convert(from input: URL, to output: URL, progress: @escaping @Sendable (Int, String) -> Void) async throws {
        guard let frameworks = Bundle.main.privateFrameworksURL,
              let library = dlopen(frameworks.appendingPathComponent("SFConvert.framework/SFConvert").path, RTLD_NOW),
              let symbol = dlsym(library, "sfc_convert") else {
            throw SteamError("esta versión no trae el conversor")
        }
        let entry = unsafeBitCast(symbol, to: Entry.self)
        let app = Bundle.main.bundlePath
        let temporary = NSTemporaryDirectory()
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            // its own thread with a big stack: Python goes deep
            let thread = Thread {
                let listener = Unmanaged.passRetained(Listener(progress))
                defer { listener.release() }
                var problem = [CChar](repeating: 0, count: 1024)
                let report: Report = { percent, text, context in
                    guard let context, let text else { return }
                    Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue().progress(Int(percent), String(cString: text))
                }
                let code = entry(app + "/python", app + "/sfconvert", input.path, output.path, temporary, report, listener.toOpaque(),
                                 &problem, Int32(problem.count))
                if code == 0 { done.resume() } else { done.resume(throwing: SteamError(String(cString: problem))) }
            }
            thread.stackSize = 16 << 20
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }
}
