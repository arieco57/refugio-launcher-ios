// Stick Fight on a TV (AirPlay screen mirroring, or a video adapter): Unity's window moves to the external screen and
// the iPhone is left as the controller. The Android side of this is com.recomp.common.ExternalDisplay.
import UIKit

@MainActor
final class ExternalScreen: NSObject {
    static let shared = ExternalScreen()

    private var started = false
    private(set) var game: UIWindow?    // Unity's window while it is on the TV
    private(set) var phone: UIWindow?   // what the iPhone shows meanwhile (the controls go on it)

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(settle), name: UIScreen.didConnectNotification, object: nil)
        center.addObserver(self, selector: #selector(settle), name: UIScreen.didDisconnectNotification, object: nil)
        center.addObserver(self, selector: #selector(settle), name: UIScreen.modeDidChangeNotification, object: nil)
        // AirPlay is turned on from Control Center, with the game inactive: look again when it is back
        center.addObserver(self, selector: #selector(settle), name: UIApplication.didBecomeActiveNotification, object: nil)
        // not from inside the game's own call
        perform(#selector(settle), with: nil, afterDelay: 0)
    }

    // right away, and again once the new screen has its final size
    @objc private func settle() {
        changed()
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(changed), object: nil)
        perform(#selector(changed), with: nil, afterDelay: 1)
    }

    // the game's options menu: on a TV the game keeps showing there and the menu is the iPhone's (PhoneMenu)
    func menu(_ open: Bool) {
        if !open { PhoneMenu.hide() }
    }

    // {width, height} in pixels of the TV while the game is on it, else empty
    var size: [Int32] {
        guard let screen = game?.screen, phone != nil else { return [] }
        return [Int32(screen.bounds.width * screen.scale), Int32(screen.bounds.height * screen.scale)]
    }

    @objc private func changed() {
        if let tv = UIScreen.screens.first(where: { $0 !== UIScreen.main }) { move(to: tv) }
        else { back() }
    }

    private func unityView(in view: UIView) -> UIView? {
        if String(describing: type(of: view)).hasPrefix("UnityView") { return view }
        for child in view.subviews {
            if let found = unityView(in: child) { return found }
        }
        return nil
    }

    private func resize(_ window: UIWindow, to screen: UIScreen) {
        window.screen = screen
        window.frame = screen.bounds
        window.rootViewController?.view.frame = window.bounds
        // Unity draws at the view's size times this: it must be the new screen's
        if let view = unityView(in: window) {
            view.contentScaleFactor = screen.scale
            view.frame = view.superview?.bounds ?? screen.bounds
            view.setNeedsLayout()
        }
        window.layoutIfNeeded()
    }

    private func move(to tv: UIScreen) {
        guard let window = game ?? UIApplication.shared.windows.first(where: { unityView(in: $0) != nil }) else { return }
        game = window
        tv.overscanCompensation = .none
        resize(window, to: tv)
        window.isHidden = false
        if phone == nil {
            let screen = UIWindow(frame: UIScreen.main.bounds)
            let controller = LandscapeController()
            controller.view.backgroundColor = .black
            let note = UILabel(frame: controller.view.bounds)
            note.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            note.text = "Jugando en la pantalla externa"
            note.textColor = UIColor(white: 1, alpha: 0.4)
            note.textAlignment = .center
            controller.view.addSubview(note)
            screen.rootViewController = controller
            phone = screen
            screen.makeKeyAndVisible()
        }
        let view = unityView(in: window)?.bounds.size ?? .zero
        Diag.step("pantalla externa \(Int(tv.bounds.width))x\(Int(tv.bounds.height)) escala \(tv.scale), vista \(Int(view.width))x\(Int(view.height))")
    }

    private func back() {
        guard let window = game else { return }
        PhoneMenu.hide()
        phone?.isHidden = true
        phone = nil
        resize(window, to: UIScreen.main)
        window.makeKeyAndVisible()
        game = nil
        Diag.step("de vuelta en el iPhone")
    }
}

private final class LandscapeController: UIViewController {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}
