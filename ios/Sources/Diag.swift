// When a game does not open there is nothing to look at on the phone. So: everything the app prints goes to
// Documents/refugio-log.txt (visible in the Files app), with the main thread's call stack if it stops answering, and
// the next time the launcher opens it offers to share that file.
import UIKit

enum Diag {
    static var log: URL { Games.documents.appendingPathComponent("refugio-log.txt") }
    // there while a game is opening; stays if it never got to run (stuck, crashed or closed by hand)
    private static var marker: URL { Games.documents.appendingPathComponent("refugio-abriendo") }

    private static let lock = NSLock()
    private static var opened = false
    private static var answered = true

    static func starting(_ game: String, reportsAlive: Bool) {
        diag_log_to(log.path)
        diag_init()
        shader_log_start(Games.documents.appendingPathComponent("refugio-shader.metal").path)
        step("abriendo \(game), iOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(ProcessInfo.processInfo.physicalMemory >> 20) MB")
        FileManager.default.createFile(atPath: marker.path, contents: nil)
        let thread = Thread { watch(reportsAlive) }
        thread.start()
    }

    static func step(_ text: String) {
        fputs("[refugio] \(Date()) \(text)\n", stderr)
    }

    // the game is running
    static func alive() {
        lock.lock()
        defer { lock.unlock() }
        guard !opened else { return }
        opened = true
        step("el juego esta andando")
        try? FileManager.default.removeItem(at: marker)
    }

    // every 5 s: does the main thread still answer? Counted in rounds, so time spent in the background does not count
    private static func watch(_ reportsAlive: Bool) {
        var missed = 0, rounds = 0
        while rounds < 60 {
            lock.lock()
            answered = false
            lock.unlock()
            DispatchQueue.main.async {
                lock.lock()
                answered = true
                lock.unlock()
            }
            Thread.sleep(forTimeInterval: 5)
            rounds += 1
            lock.lock()
            let ok = answered, running = opened
            lock.unlock()
            missed = ok ? 0 : missed + 1
            // 25 s and 60 s without an answer: where is it?
            if missed == 5 || missed == 12 {
                step("el hilo principal no responde hace \(missed * 5) s")
                diag_dump_main()
            }
            // a game that cannot tell: answering after 30 s is enough
            if !reportsAlive && !running && ok && rounds >= 6 { alive() }
            if reportsAlive && !running && rounds == 18 {
                step("a los 90 s el juego todavia no arranco")
                diag_dump_main()
            }
        }
    }

    // from the launcher's screen, when it opens
    @MainActor
    static func offerReport(from controller: UIViewController) {
        guard FileManager.default.fileExists(atPath: marker.path) else { return }
        try? FileManager.default.removeItem(at: marker)
        let alert = UIAlertController(title: "El juego no llegó a abrir",
                                      message: "La última vez se quedó cargando. Se guardó un informe de lo que pasó.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Compartir informe", style: .default) { _ in
            let share = UIActivityViewController(activityItems: [log], applicationActivities: nil)
            share.popoverPresentationController?.sourceView = controller.view
            share.popoverPresentationController?.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 1, height: 1)
            controller.present(share, animated: true)
        })
        alert.addAction(UIAlertAction(title: "Ahora no", style: .cancel))
        controller.present(alert, animated: true)
    }
}
