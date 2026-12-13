// On-screen controls for Stick Fight (the Android VirtualPad.java): a movement stick on the left; on the right an aim
// stick that hits while held, plus jump, block and throw. Merged with a physical controller, which hides them.
// They fade out after 5 s without a touch, and a touch anywhere only brings them back. In Stick Fight, touches that
// miss every control go to the game's menus. The Forest has its own buttons while playing and the plain Xbox pad in menus
// (the Android com.recomp.common.Pad); there a finger on the screen never reaches the game: that is what its mouse mode
// is for, and with it on there is no pad.
import UIKit
import GameController

private let up: Int32 = 0x1, down: Int32 = 0x2, left: Int32 = 0x4, right: Int32 = 0x8, start: Int32 = 0x10, back: Int32 = 0x20,
            l3: Int32 = 0x40, r3: Int32 = 0x80, lb: Int32 = 0x100, rb: Int32 = 0x200, a: Int32 = 0x1000, b: Int32 = 0x2000, x: Int32 = 0x4000, y: Int32 = 0x8000

private final class Control {
    // stick: left. aim: right stick that hits while held. rstick: plain right stick. drag: holds the right trigger and
    // turns the camera by dragging. look: invisible area that turns the camera. latch: a tap turns it on, another off.
    // trigger: bit 0 = left, 1 = right
    // mouse: puts the controls away so the finger reaches the game as a mouse, and brings them back
    enum Kind { case stick, aim, button, trigger, rstick, drag, look, latch, mouse }
    let kind: Kind
    let bit: Int32
    let label: String
    let color: UIColor
    let center: CGPoint
    let radius: CGFloat
    let wide: CGFloat              // > 0: a pill this wide (its height is twice the radius)
    var touch: UITouch?
    var offset = CGPoint.zero      // stick deflection -1...1
    var origin = CGPoint.zero      // drag / look: where the finger landed
    var latched = false
    var area = CGRect.zero         // look

    init(_ kind: Kind, _ bit: Int32, _ label: String, _ color: UIColor, _ center: CGPoint, _ radius: CGFloat, wide: CGFloat = 0) {
        self.kind = kind; self.bit = bit; self.label = label; self.color = color; self.center = center; self.radius = radius
        self.wide = wide
    }
    var box: CGRect { CGRect(x: center.x - wide / 2, y: center.y - radius, width: wide, height: radius * 2) }
    var isStick: Bool { kind == .stick || kind == .aim || kind == .rstick }
    var follows: Bool { isStick || kind == .drag || kind == .look }
    func hit(_ p: CGPoint) -> Bool {
        if kind == .look { return area.contains(p) }
        if wide > 0 { return box.insetBy(dx: -radius * 0.35, dy: -radius * 0.35).contains(p) }
        return hypot(p.x - center.x, p.y - center.y) <= radius * (isStick || kind == .drag ? 1.5 : 1.2)
    }
}

final class TouchPad: UIView {
    private static var view: TouchPad?
    private static var wanted = true
    private static var lastTouch = Date()

    private static var hides = true
    private static var mouse = false        // the MOUSE button is on (Stick Fight and Raft)

    enum Layout { case stickFight, forest, xbox, raft, raftMenu }
    private static var layout = Layout.stickFight

    static func use(_ new: Layout) {
        guard new != layout else { return }
        layout = new
        view?.relayout()
    }

    static var idle: Bool { hides && Date().timeIntervalSince(lastTouch) > 5 }

    static func autoHide(_ on: Bool) {
        guard on != hides else { return }
        hides = on
        lastTouch = Date()
        view?.wake()
        view?.asleep = false
    }

    static func show(_ on: Bool) {
        wanted = on
        apply()
    }

    private static var window: UIWindow? {
        ExternalScreen.shared.phone ?? UIApplication.shared.windows.first { $0.isKeyWindow }
    }

    // called every frame through state(): also follows the game's window and a controller being plugged in
    private static func apply() {
        let on = wanted && GCController.controllers().isEmpty
        if on, let window {
            if view == nil { view = TouchPad(frame: window.bounds) }
            if let view, view.superview !== window || window.subviews.last(where: { !($0 is GameGear) }) !== view {
                view.frame = window.bounds
                window.addSubview(view)
            }
        } else if !on {
            view?.removeFromSuperview()
            view = nil
        }
    }

    // {buttons (XInput bits), lx, ly, rx, ry, lt, rt}
    static func state() -> [Float] {
        apply()
        var buttons: Int32 = 0
        var axes: [Float] = [0, 0, 0, 0, 0, 0]
        var swapped: Float = 0      // a real controller is in this state with its buttons swapped
        for c in view?.controls ?? [] {
            switch c.kind {
            case .stick: axes[0] = Float(c.offset.x); axes[1] = Float(-c.offset.y)
            case .aim: if c.touch != nil { axes[2] = Float(c.offset.x); axes[3] = Float(-c.offset.y); axes[5] = 1 }
            case .rstick, .look: if c.touch != nil { axes[2] = Float(c.offset.x); axes[3] = Float(-c.offset.y) }
            case .drag: if c.touch != nil { axes[2] = Float(c.offset.x); axes[3] = Float(-c.offset.y); axes[5] = 1 }
            case .trigger: if c.touch != nil { axes[c.bit == 0 ? 4 : 5] = 1 }
            case .button: if c.touch != nil { buttons |= c.bit }
            case .latch: if c.latched { buttons |= c.bit }
            case .mouse: break
            }
        }
        if let pad = GCController.controllers().compactMap({ $0.extendedGamepad }).first {
            let swap = Settings.swapAB
            swapped = swap ? 1 : 0
            let pairs: [(GCControllerButtonInput?, Int32)] = [
                (pad.buttonA, swap ? b : a), (pad.buttonB, swap ? a : b), (pad.buttonX, swap ? y : x), (pad.buttonY, swap ? x : y),
                (pad.leftShoulder, lb), (pad.rightShoulder, rb), (pad.buttonMenu, start), (pad.buttonOptions, back),
                (pad.leftThumbstickButton, l3), (pad.rightThumbstickButton, r3),
                (pad.dpad.up, up), (pad.dpad.down, down), (pad.dpad.left, left), (pad.dpad.right, right)]
            for (input, bit) in pairs where input?.isPressed == true { buttons |= bit }
            let physical = [pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value, pad.rightThumbstick.xAxis.value,
                            pad.rightThumbstick.yAxis.value, pad.leftTrigger.value, pad.rightTrigger.value]
            for i in 0..<6 where abs(physical[i]) > abs(axes[i]) { axes[i] = physical[i] }
        }
        GameKeys.add(to: &buttons, &axes)
        return [Float(buttons)] + axes + [swapped]
    }

    private var controls: [Control] = []
    private var laid = CGSize.zero
    private var timer: Timer?
    private var asleep = false          // faded away: the next touch only wakes the controls

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentMode = .redraw
        TouchPad.lastTouch = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.controls.contains(where: { $0.touch != nil }) { TouchPad.lastTouch = Date() }
            else if TouchPad.idle && !self.asleep {
                self.asleep = true
                // not all the way to 0: iOS gives no touches to a view it considers invisible
                UIView.animate(withDuration: 0.7, delay: 0, options: .allowUserInteraction) { self.alpha = 0.02 }
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        timer?.invalidate()
    }

    // drops everything held and lays the controls out again
    private func relayout() {
        controls = []
        laid = .zero
        setNeedsLayout()
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laid else { return }
        laid = bounds.size
        let w = bounds.width, h = bounds.height, u = h / 10
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor { UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
        // every button in the launcher's green
        let green = rgb(148, 195, 153)
        let act = green, jump = green, grab = green, alt = green, plain = green
        func at(_ px: CGFloat, _ py: CGFloat) -> CGPoint { CGPoint(x: px, y: py) }
        func pill(_ bit: Int32, _ label: String, _ px: CGFloat, _ py: CGFloat, _ wide: CGFloat, _ high: CGFloat) -> Control {
            Control(.button, bit, label, plain, at(px, py), high / 2, wide: wide)
        }
        switch TouchPad.layout {
        case .forest:       // com.forestrecomp.VirtualPad: the buttons ForestPad.Mask maps to each action
            let camera = Control(.look, 0, "", plain, .zero, u * 1.3)
            camera.area = CGRect(x: w * 0.4, y: u * 1.4, width: w * 0.6, height: h - u * 1.4)
            controls = [
                Control(.stick, 0, "", plain, at(u * 2.8, h - u * 2.6), u * 1.55),
                Control(.drag, 1, "GOLPEAR", act, at(w - u * 4, h - u * 3.2), u * 1.15),
                Control(.button, a, "SALTAR", jump, at(w - u * 1.6, h - u * 3.4), u * 0.85),
                Control(.button, x, "AGARRAR", grab, at(w - u * 1.8, h - u * 5.7), u * 0.85),
                Control(.trigger, 0, "CUBRIR", alt, at(w - u * 4.3, h - u * 5.7), u * 0.75),
                Control(.button, b, "AGACHAR", plain, at(w - u * 6.2, h - u * 1.8), u * 0.75),
                Control(.latch, l3, "CORRER", plain, at(u * 1.4, h - u * 5.2), u * 0.68),
                pill(start, "MENU", u * 1.5, u * 1.5, u * 2, u * 0.8),
                pill(y, "MOCHILA", u * 3.8, u * 1.5, u * 2.2, u * 0.8),
                pill(rb, "LIBRO", u * 6.1, u * 1.5, u * 2, u * 0.8),
                pill(r3, "GIRAR", u * 1.5, u * 2.7, u * 2, u * 0.8),
                pill(lb, "ENCENDEDOR", u * 3.8, u * 2.7, u * 2.2, u * 0.8),
                pill(back, "SOLTAR", u * 6.1, u * 2.7, u * 2, u * 0.8),
                pill(up, "1", w / 2 - u * 1.8, h - u * 0.6, u, u * 0.8),
                pill(left, "2", w / 2 - u * 0.6, h - u * 0.6, u, u * 0.8),
                pill(right, "3", w / 2 + u * 0.6, h - u * 0.6, u, u * 0.8),
                pill(down, "4", w / 2 + u * 1.8, h - u * 0.6, u, u * 0.8),
                camera,
            ]
        case .raft:         // com.raftrecomp.VirtualPad: buttons named after what they do, the camera by dragging
            let camera = Control(.look, 0, "", plain, .zero, u * 1.3)
            camera.area = CGRect(x: w * 0.4, y: u * 1.4, width: w * 0.6, height: h - u * 1.4)
            controls = [
                Control(.stick, 0, "", plain, at(u * 2.8, h - u * 2.6), u * 1.55),
                Control(.drag, 1, "USAR", act, at(w - u * 4, h - u * 3.2), u * 1.15),
                Control(.button, a, "SALTAR", jump, at(w - u * 1.6, h - u * 3.4), u * 0.85),
                Control(.button, x, "AGARRAR", grab, at(w - u * 1.8, h - u * 5.7), u * 0.85),
                Control(.trigger, 0, "2ª", alt, at(w - u * 4.3, h - u * 5.7), u * 0.65),
                Control(.button, b, "AGACHAR", plain, at(w - u * 6.2, h - u * 1.8), u * 0.75),
                Control(.latch, l3, "CORRER", plain, at(u * 1.4, h - u * 5.2), u * 0.68),
                pill(start, "MENU", u * 1.5, u * 1.5, u * 2, u * 0.8),
                pill(y, "MOCHILA", u * 3.8, u * 1.5, u * 2.2, u * 0.8),
                pill(down, "DIARIO", u * 6.1, u * 1.5, u * 2, u * 0.8),
                pill(right, "GIRAR", u * 1.5, u * 2.7, u * 2, u * 0.8),
                pill(left, "QUITAR", u * 3.8, u * 2.7, u * 2.2, u * 0.8),
                pill(lb, "◀", w / 2 - u * 4.4, h - u * 0.55, u * 1.1, u * 0.8),
                pill(rb, "▶", w / 2 + u * 4.4, h - u * 0.55, u * 1.1, u * 0.8),
                camera,
            ]
        case .raftMenu:     // a menu is open: it can be touched directly, so the left side (where it is) stays clear
            let off = u * 1.15, br = u * 0.62, ds = u * 0.95
            let ax = w - u * 2.3, dx = w - u * 6.8, y0 = u * 6.6      // the two crosses side by side, at one height
            controls = [
                Control(.button, a, "A", jump, at(ax, y0 + off), br),
                Control(.button, b, "B", act, at(ax + off, y0), br),
                Control(.button, x, "X", grab, at(ax - off, y0), br),
                Control(.button, y, "Y", alt, at(ax, y0 - off), br),
                pill(up, "▲", dx, y0 - ds, ds, ds),
                pill(down, "▼", dx, y0 + ds, ds, ds),
                pill(left, "◀", dx - ds, y0, ds, ds),
                pill(right, "▶", dx + ds, y0, ds, ds),
                pill(lb, "L1", dx, y0 - u * 3.1, u * 2.4, u * 0.85),       // the game's tabs, over each cross
                pill(rb, "R1", ax, y0 - u * 3.1, u * 2.4, u * 0.85),
                pill(start, "MENU", w / 2, u * 0.7, u * 2.2, u * 0.8),
            ]
        case .xbox:
            let ax = w - u * 2.3, ay = u * 5.6, off = u * 1.15, br = u * 0.62
            let dx = u * 5.7, dy = u * 6, ds = u * 0.95
            controls = [
                Control(.stick, 0, "", plain, at(u * 2.6, h - u * 2.5), u * 1.55),
                Control(.rstick, 0, "", plain, at(w - u * 5.6, h - u * 2), u * 1.35),
                Control(.button, a, "A", jump, at(ax, ay + off), br),
                Control(.button, b, "B", act, at(ax + off, ay), br),
                Control(.button, x, "X", grab, at(ax - off, ay), br),
                Control(.button, y, "Y", alt, at(ax, ay - off), br),
                pill(up, "▲", dx, dy - ds, ds, ds),
                pill(down, "▼", dx, dy + ds, ds, ds),
                pill(left, "◀", dx - ds, dy, ds, ds),
                pill(right, "▶", dx + ds, dy, ds, ds),
                Control(.trigger, 0, "LT", plain, at(u * 1.7, u * 1.9), u * 0.45, wide: u * 2.4),
                pill(lb, "LB", u * 1.7, u * 3.1, u * 2.4, u * 0.9),
                Control(.trigger, 1, "RT", plain, at(w - u * 1.7, u * 1.9), u * 0.45, wide: u * 2.4),
                pill(rb, "RB", w - u * 1.7, u * 3.1, u * 2.4, u * 0.9),
                pill(back, "VIEW", w / 2 - u * 1.4, u * 0.9, u * 1.8, u * 0.8),
                pill(start, "MENU", w / 2 + u * 1.4, u * 0.9, u * 1.8, u * 0.8),
                Control(.button, l3, "L3", plain, at(u * 5, h - u * 0.95), u * 0.48),
                Control(.button, r3, "R3", plain, at(w - u * 8, h - u * 0.95), u * 0.48),
            ]
        case .stickFight:
            controls = [
                Control(.stick, 0, "", plain, at(u * 3, h - u * 2.8), u * 1.55),
                Control(.aim, 0, "PEGAR", act, at(w - u * 3, h - u * 3), u * 1.45),
                Control(.button, a, "SALTAR", jump, at(w - u * 6.3, h - u * 1.7), u * 0.95),
                Control(.button, y, "TIRAR", alt, at(w - u * 2, h - u * 6), u * 0.72),
                Control(.trigger, 0, "CUBRIR", grab, at(w - u * 5, h - u * 4.7), u * 0.78),
                Control(.button, start, "MENU", plain, at(w / 2, u * 0.6), u * 0.35, wide: u * 1.5),
            ]
        }
        // The Forest has its own "mouse mode" in its options
        if [.stickFight, .raft, .raftMenu].contains(TouchPad.layout) {
            if TouchPad.mouse { controls = [] }
            let button = Control(.mouse, 0, TouchPad.mouse ? "MOUSE ✓" : "MOUSE", plain, at(w / 2, u * 1.75), u * 0.38, wide: u * 2.2)
            button.latched = TouchPad.mouse
            controls.append(button)
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let g = UIGraphicsGetCurrentContext() else { return }
        let glass = UIColor(red: 12 / 255, green: 19 / 255, blue: 15 / 255, alpha: 1)
        let ink = UIColor(red: 237 / 255, green: 243 / 255, blue: 237 / 255, alpha: 1)
        let width = max(1, bounds.height / 10 * 0.055)
        func shape(_ path: UIBezierPath, _ fill: UIColor, _ line: UIColor?) {
            g.setFillColor(fill.cgColor)
            g.addPath(path.cgPath)
            g.fillPath()
            guard let line else { return }
            g.setStrokeColor(line.cgColor)
            g.setLineWidth(width)
            g.addPath(path.cgPath)
            g.strokePath()
        }
        func circle(_ p: CGPoint, _ r: CGFloat) -> UIBezierPath {
            UIBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        for c in controls {
            let on = c.touch != nil || c.latched
            if c.kind == .look {
                guard on else { continue }
                g.setStrokeColor(c.color.withAlphaComponent(0.35).cgColor)
                g.setLineWidth(width)
                g.addPath(circle(c.origin, c.radius).cgPath)
                g.strokePath()
                shape(circle(CGPoint(x: c.origin.x + c.offset.x * c.radius, y: c.origin.y + c.offset.y * c.radius), c.radius * 0.4),
                      c.color.withAlphaComponent(0.35), nil)
                continue
            }
            var label = c.center
            var color = ink.withAlphaComponent(0.9)
            var size = c.radius * (c.label.count > 2 ? 0.4 : 0.75)
            if c.isStick {
                shape(circle(c.center, c.radius), glass.withAlphaComponent(0.31), c.color.withAlphaComponent(on ? 0.78 : 0.47))
                label = CGPoint(x: c.center.x + c.offset.x * c.radius, y: c.center.y + c.offset.y * c.radius)
                shape(circle(label, c.radius * 0.48), c.color.withAlphaComponent(on ? 0.75 : 0.43), nil)
                size = c.radius * 0.25
            } else {
                let path = c.wide > 0 ? UIBezierPath(roundedRect: c.box, cornerRadius: c.radius * 0.7) : circle(c.center, c.radius)
                shape(path, on ? c.color.withAlphaComponent(0.73) : glass.withAlphaComponent(0.45), c.color.withAlphaComponent(on ? 1 : 0.73))
                if on { color = glass }
                if c.wide > 0 { size = c.radius * 0.78 }
            }
            func written(_ s: CGFloat) -> NSAttributedString {
                NSAttributedString(string: c.label, attributes: [.font: UIFont.boldSystemFont(ofSize: s), .foregroundColor: color])
            }
            var text = written(size)
            let room = (c.wide > 0 ? c.wide : c.radius * 2) * 0.84
            if text.size().width > room { text = written(size * room / text.size().width) }
            let extent = text.size()
            text.draw(at: CGPoint(x: label.x - extent.width / 2, y: label.y - extent.height / 2))
        }
    }

    private func wake() {
        TouchPad.lastTouch = Date()
        layer.removeAllAnimations()
        alpha = 1
    }

    // every touch on the screen passes through here: wakes the controls
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        wake()
        let layout = TouchPad.layout
        var takes = controls.contains { $0.hit(point) }
        // Stick Fight's and Raft's menus are used by touching them. While playing Raft only the corner of its own
        // "Opciones" button is left to the game
        if layout == .forest || layout == .xbox { takes = true }
        if layout == .raft && !TouchPad.mouse && !(point.x > bounds.width * 0.75 && point.y < bounds.height * 0.14) { takes = true }
        if !takes { asleep = false }
        return takes
    }

    private func move(_ c: Control, to p: CGPoint) {
        // sticks: from their center; drag / look: from where the finger landed
        let from = c.isStick ? c.center : c.origin
        let reach = c.kind == .drag ? c.radius * 1.3 : c.radius
        var dx = (p.x - from.x) / reach, dy = (p.y - from.y) / reach
        let length = hypot(dx, dy)
        if length > 1 { dx /= length; dy /= length }
        c.offset = CGPoint(x: dx, y: dy)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if asleep {         // this touch was to bring the controls back, not to press one nobody could see
            asleep = false
            return
        }
        for t in touches {
            let p = t.location(in: self)
            let free = controls.filter { $0.touch == nil && $0.hit(p) }
            // the camera area only gets what no button takes
            let near = free.filter { $0.kind != .look }.min(by: { hypot(p.x - $0.center.x, p.y - $0.center.y) < hypot(p.x - $1.center.x, p.y - $1.center.y) })
            guard let c = near ?? free.first else { continue }
            if c.kind == .mouse {
                TouchPad.mouse.toggle()
                relayout()
                return
            }
            c.touch = t
            c.origin = p
            if c.isStick { move(c, to: p) }
            if c.kind == .latch { c.latched.toggle() }
        }
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for c in controls where c.follows {
            if let t = c.touch, touches.contains(t) { move(c, to: t.location(in: self)) }
        }
        setNeedsDisplay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for c in controls {
            if let t = c.touch, touches.contains(t) {
                c.touch = nil
                c.offset = .zero
                if c.kind == .stick { controls.forEach { if $0.kind == .latch { $0.latched = false } } }     // stopped walking: stop running
            }
        }
        setNeedsDisplay()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }
}
