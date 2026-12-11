// The launcher on a TV (AirPlay screen mirroring, or a video adapter): the page moves there, laid out for that
// screen, and the iPhone becomes its remote: a trackpad (a mouse moves the same pointer) and buttons. A gamepad and
// a keyboard work through LauncherPad. Android's side of this is com.refugio.LauncherTv; games have ExternalScreen.
import GameController
import UIKit
import WebKit

@MainActor
final class LauncherTV: NSObject {
    private static let pageWidth: CGFloat = 1100     // how wide the page is laid out, whatever the screen's size

    private let web: WKWebView
    private unowned let home: UIViewController
    private let act: (String) -> Void
    private var window: UIWindow?
    private var remote: UIView?
    private let pointer = UIView(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
    private var stopped = false

    var on: Bool { window != nil }

    init(web: WKWebView, home: UIViewController, act: @escaping (String) -> Void) {
        self.web = web
        self.home = home
        self.act = act
        super.init()
        pointer.backgroundColor = .white
        pointer.layer.cornerRadius = 9
        pointer.layer.borderWidth = 2
        pointer.layer.borderColor = UIColor.black.cgColor
        pointer.isHidden = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(changed), name: UIScreen.didConnectNotification, object: nil)
        center.addObserver(self, selector: #selector(changed), name: UIScreen.didDisconnectNotification, object: nil)
        center.addObserver(self, selector: #selector(fit), name: UIScreen.modeDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(mouse), name: .GCMouseDidConnect, object: nil)
        mouse()
        changed()
    }

    // a game starts: the TV is the game's from now on
    func stop() {
        stopped = true
        hide()
    }

    @objc private func changed() {
        guard !stopped else { return }
        if let tv = UIScreen.screens.first(where: { $0 !== UIScreen.main }) { if window == nil { show(on: tv) } }
        else { hide() }
    }

    private func show(on screen: UIScreen) {
        screen.overscanCompensation = .none
        let window = UIWindow(frame: screen.bounds)
        window.screen = screen
        let controller = UIViewController()
        controller.view.backgroundColor = .black
        window.rootViewController = controller

        web.removeFromSuperview()
        controller.view.frame = screen.bounds
        controller.view.clipsToBounds = true
        controller.view.addSubview(web)
        pointer.center = CGPoint(x: screen.bounds.midX, y: screen.bounds.midY)
        controller.view.addSubview(pointer)
        window.isHidden = false
        self.window = window
        fit()
        // the TV's final size can arrive a moment later
        perform(#selector(fit), with: nil, afterDelay: 1)

        let remote = makeRemote()
        remote.frame = home.view.bounds
        remote.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        home.view.addSubview(remote)
        self.remote = remote
    }

    // The page is laid out pageWidth wide, with the TV's shape, and the whole view is then scaled to fill it. (Zooming
    // the page instead left part of it off the screen, and clicks landed somewhere else.)
    @objc private func fit() {
        guard let window, let view = window.rootViewController?.view else { return }
        window.frame = window.screen.bounds
        view.frame = window.bounds
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let scale = size.width / Self.pageWidth
        web.autoresizingMask = []
        web.transform = .identity
        web.bounds = CGRect(x: 0, y: 0, width: Self.pageWidth, height: size.height / scale)
        web.center = CGPoint(x: size.width / 2, y: size.height / 2)
        web.transform = CGAffineTransform(scaleX: scale, y: scale)
        web.scrollView.contentOffset = .zero
    }

    private func hide() {
        guard window != nil else { return }
        web.removeFromSuperview()
        web.transform = .identity
        web.frame = home.view.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        home.view.addSubview(web)
        pointer.removeFromSuperview()
        remote?.removeFromSuperview()
        remote = nil
        window?.isHidden = true
        window = nil
    }

    // MARK: the pointer

    private func move(_ dx: CGFloat, _ dy: CGFloat) {
        guard let bounds = window?.bounds else { return }
        pointer.isHidden = false
        pointer.center = CGPoint(x: min(max(pointer.center.x + dx, 0), bounds.width - 1),
                                 y: min(max(pointer.center.y + dy, 0), bounds.height - 1))
    }

    private func click() {
        guard let view = window?.rootViewController?.view else { return }
        let at = view.convert(pointer.center, to: web)      // in the page's own points
        web.evaluateJavaScript("""
        (() => { const hit = document.elementFromPoint(\(Int(at.x)), \(Int(at.y)));
                 if (!hit) return;
                 const e = hit.closest('button,a,input,select,label') || hit;
                 e.focus?.(); e.click?.() })()
        """)
    }

    private func scroll(_ dy: CGFloat) {
        web.evaluateJavaScript("(document.querySelector('dialog[open]')||document.scrollingElement).scrollBy(0, \(Int(dy)))")
    }

    @objc private func mouse() {
        guard let input = GCMouse.current?.mouseInput else { return }
        input.mouseMovedHandler = { [weak self] _, x, y in
            DispatchQueue.main.async { self?.move(CGFloat(x), CGFloat(-y)) }
        }
        input.leftButton.pressedChangedHandler = { [weak self] _, _, down in
            DispatchQueue.main.async { if down, self?.on == true { self?.click() } }
        }
        input.rightButton?.pressedChangedHandler = { [weak self] _, _, down in
            DispatchQueue.main.async { if down, self?.on == true { self?.act("back") } }
        }
        input.scroll.yAxis.valueChangedHandler = { [weak self] _, value in
            DispatchQueue.main.async { if self?.on == true { self?.scroll(CGFloat(-value) * 40) } }
        }
    }

    // MARK: the iPhone: the remote

    private func makeRemote() -> UIView {
        let all = UIView()
        all.backgroundColor = UIColor(red: 12 / 255, green: 19 / 255, blue: 15 / 255, alpha: 1)

        let pad = UILabel()
        pad.text = "Refugio está en la pantalla externa\n\nDeslizá para mover el puntero · Tocá para elegir · Dos dedos para bajar"
        pad.numberOfLines = 0
        pad.textAlignment = .center
        pad.textColor = UIColor(white: 1, alpha: 0.6)
        pad.font = .systemFont(ofSize: 15)
        pad.backgroundColor = UIColor(red: 20 / 255, green: 31 / 255, blue: 24 / 255, alpha: 1)
        pad.layer.cornerRadius = 12
        pad.clipsToBounds = true
        pad.isUserInteractionEnabled = true
        pad.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        pad.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged)))

        let row = UIStackView()
        row.spacing = 8
        row.distribution = .fillEqually
        for (title, action) in [("Volver", "back"), ("◀", "left"), ("▲", "up"), ("▼", "down"), ("▶", "right"), ("Elegir", "ok")] {
            let button = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.act(action) })
            button.setTitle(title, for: .normal)
            button.setTitleColor(UIColor(red: 237 / 255, green: 243 / 255, blue: 237 / 255, alpha: 1), for: .normal)
            button.titleLabel?.font = .boldSystemFont(ofSize: 16)
            button.backgroundColor = UIColor(red: 32 / 255, green: 52 / 255, blue: 40 / 255, alpha: 1)
            button.layer.cornerRadius = 12
            row.addArrangedSubview(button)
        }

        for view in [pad, row] {
            view.translatesAutoresizingMaskIntoConstraints = false
            all.addSubview(view)
        }
        let safe = all.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            pad.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            pad.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            pad.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            pad.bottomAnchor.constraint(equalTo: row.topAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: pad.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: pad.trailingAnchor),
            row.heightAnchor.constraint(equalToConstant: 52),
            row.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8)])
        return all
    }

    @objc private func tapped() { click() }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        let by = pan.translation(in: pan.view)
        pan.setTranslation(.zero, in: pan.view)
        if pan.numberOfTouches > 1 { scroll(-by.y * 2) }
        else { move(by.x * 1.4, by.y * 1.4) }
    }
}
