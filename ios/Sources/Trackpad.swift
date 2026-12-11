import UIKit

// With the game on a TV and its mouse mode on, the iPhone is a trackpad: sliding moves a pointer on the TV, a tap
// clicks there, and holding the button at the bottom keeps the click down (to drag things).
@MainActor
final class Trackpad: UIView {
    private static var view: Trackpad?
    private static var dot: UIView?
    private static var wanted = false
    private static var at = CGPoint(x: 0.5, y: 0.5)     // the pointer, 0...1 of the TV from its top left
    private static var held = false
    private static var tapped = Date.distantPast

    static func want(_ on: Bool) {
        wanted = on
        apply()
    }

    // {x, y, button down}, or nothing while there is no trackpad
    static func state() -> [Float] {
        apply()
        guard view != nil else { return [] }
        let down = held || Date().timeIntervalSince(tapped) < 0.15
        return [Float(at.x), Float(at.y), down ? 1 : 0]
    }

    private static func apply() {
        guard wanted, let phone = ExternalScreen.shared.phone, let tv = ExternalScreen.shared.game else {
            view?.removeFromSuperview()
            view = nil
            dot?.removeFromSuperview()
            dot = nil
            held = false
            return
        }
        let pad = view ?? Trackpad(frame: phone.bounds)
        view = pad
        if pad.superview !== phone {
            pad.frame = phone.bounds
            phone.addSubview(pad)
        }
        let pointer = dot ?? makeDot()
        dot = pointer
        if pointer.superview !== tv || tv.subviews.last !== pointer { tv.addSubview(pointer) }
        pointer.center = CGPoint(x: at.x * tv.bounds.width, y: at.y * tv.bounds.height)
    }

    private static func makeDot() -> UIView {
        let dot = UIView(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
        dot.backgroundColor = .white
        dot.layer.cornerRadius = 11
        dot.layer.borderWidth = 3
        dot.layer.borderColor = UIColor.black.cgColor
        dot.isUserInteractionEnabled = false
        return dot
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = UIColor(red: 12 / 255, green: 19 / 255, blue: 15 / 255, alpha: 1)

        let hint = UILabel()
        hint.text = "Deslizá para mover el puntero · Tocá para hacer clic"
        hint.textColor = UIColor(white: 1, alpha: 0.5)
        hint.font = .systemFont(ofSize: 15)
        hint.textAlignment = .center

        let button = UIButton(type: .custom)
        button.setTitle("Mantener clic", for: .normal)
        button.titleLabel?.font = .boldSystemFont(ofSize: 16)
        button.backgroundColor = UIColor(red: 32 / 255, green: 52 / 255, blue: 40 / 255, alpha: 1)
        button.layer.cornerRadius = 12
        button.addAction(UIAction { _ in Trackpad.held = true }, for: .touchDown)
        button.addAction(UIAction { _ in Trackpad.held = false }, for: [.touchUpInside, .touchUpOutside, .touchCancel])

        for view in [hint, button] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.centerXAnchor.constraint(equalTo: centerXAnchor),
            button.widthAnchor.constraint(equalToConstant: 260),
            button.heightAnchor.constraint(equalToConstant: 52),
            button.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -10)])

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag)))
    }

    required init?(coder: NSCoder) { nil }

    @objc private func tap() { Trackpad.tapped = Date() }

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        let by = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        Trackpad.at.x = min(max(Trackpad.at.x + by.x * 1.4 / max(bounds.width, 1), 0), 1)
        Trackpad.at.y = min(max(Trackpad.at.y + by.y * 1.4 / max(bounds.height, 1), 0), 1)
        Trackpad.apply()
    }
}
