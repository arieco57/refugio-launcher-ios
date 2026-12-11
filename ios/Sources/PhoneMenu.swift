// The game's options menu on the iPhone while the game is on a TV. The game describes it as lines of text
// (RecompUI.cs) and gets back what was touched, so any game that uses that menu gets this one.
import UIKit

@MainActor
final class PhoneMenu: UIView {
    private static var view: PhoneMenu?
    private static var spec = ""
    private static var events: [String] = []

    static func show(_ text: String) {
        spec = text
        guard let phone = ExternalScreen.shared.phone else { return }
        let menu = view ?? PhoneMenu(frame: phone.bounds)
        view = menu
        if menu.superview !== phone {
            menu.frame = phone.bounds
            phone.addSubview(menu)
            menu.drawn = nil
        }
        menu.draw(spec)
    }

    // "line <tab> value" of the oldest touch, or empty
    static func take() -> String {
        if let menu = view {
            menu.superview?.bringSubviewToFront(menu)
            if menu.drawn != spec { menu.draw(spec) }       // it waited for a finger to let go of a slider
        }
        return events.isEmpty ? "" : events.removeFirst()
    }

    static func hide() {
        view?.removeFromSuperview()
        view = nil
        spec = ""
        events = []
    }

    private static func touched(_ line: Int, _ value: String = "") {
        events.append("\(line)\t\(value)")
    }

    private let scroll = UIScrollView()
    private let list = UIStackView()
    private let bottom = UIStackView()
    private var drawn: String?

    private static let ink = UIColor(red: 237 / 255, green: 243 / 255, blue: 237 / 255, alpha: 1)
    private static let muted = UIColor(red: 178 / 255, green: 194 / 255, blue: 182 / 255, alpha: 1)
    private static let accent = UIColor(red: 148 / 255, green: 195 / 255, blue: 153 / 255, alpha: 1)
    private static let dark = UIColor(red: 12 / 255, green: 19 / 255, blue: 15 / 255, alpha: 1)
    private static let panel = UIColor(red: 26 / 255, green: 37 / 255, blue: 30 / 255, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = Self.dark
        overrideUserInterfaceStyle = .dark
        list.axis = .vertical
        list.spacing = 10
        bottom.axis = .horizontal
        bottom.spacing = 10
        bottom.distribution = .fillEqually
        for v in [scroll, bottom, list] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        scroll.addSubview(list)
        addSubview(scroll)
        addSubview(bottom)
        let safe = safeAreaLayoutGuide
        let wide = list.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -8),
            bottom.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            bottom.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            bottom.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
            bottom.heightAnchor.constraint(equalToConstant: 46),
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            list.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            list.widthAnchor.constraint(lessThanOrEqualToConstant: 620),
            wide,
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func draw(_ text: String) {
        // not under a finger that is moving a slider
        if list.arrangedSubviews.contains(where: { row in row.subviews.contains { ($0 as? UISlider)?.isTracking == true } }) { return }
        drawn = text
        for v in list.arrangedSubviews + bottom.arrangedSubviews { v.removeFromSuperview() }
        var pause: UIView?, leave: UIView?, close: UIView?
        for (line, item) in text.components(separatedBy: "\u{1e}").enumerated() {
            let p = item.components(separatedBy: "\u{1f}")
            guard p.count > 1 else { continue }
            switch p[0] {
            case "T": list.addArrangedSubview(label(p[1], .boldSystemFont(ofSize: 24), Self.ink))
            case "H": list.addArrangedSubview(label(p[1].uppercased(), .boldSystemFont(ofSize: 13), Self.accent))
            case "L": list.addArrangedSubview(label(p[1], .systemFont(ofSize: 17), Self.ink))
            case "N": list.addArrangedSubview(label(p[1], .systemFont(ofSize: 14), Self.muted))
            case "G" where p.count > 2:
                let toggle = UISwitch()
                toggle.isOn = p[2] == "1"
                toggle.onTintColor = Self.accent
                toggle.addAction(UIAction { _ in Self.touched(line) }, for: .valueChanged)
                list.addArrangedSubview(row(p[1], toggle))
            case "C" where p.count > 3:
                let choices = UISegmentedControl(items: Array(p[3...]))
                let at = Int(p[2]) ?? -1
                if at >= 0 && at < choices.numberOfSegments { choices.selectedSegmentIndex = at }
                choices.selectedSegmentTintColor = Self.accent
                choices.setTitleTextAttributes([.foregroundColor: Self.dark], for: .selected)
                choices.heightAnchor.constraint(equalToConstant: 40).isActive = true
                choices.addAction(UIAction { [weak choices] _ in
                    if let c = choices { Self.touched(line, String(c.selectedSegmentIndex)) }
                }, for: .valueChanged)
                list.addArrangedSubview(label(p[1], .systemFont(ofSize: 17), Self.ink))
                list.addArrangedSubview(choices)
            case "B":
                let buttons = UIStackView(arrangedSubviews: p[1...].enumerated().map { i, name in
                    button(name, line, String(i))
                })
                buttons.spacing = 8
                buttons.distribution = .fillEqually
                list.addArrangedSubview(buttons)
            case "S" where p.count > 4:
                let slider = UISlider()
                slider.minimumValue = Float(p[3]) ?? 0
                slider.maximumValue = Float(p[4]) ?? 1
                slider.value = Float(p[2]) ?? 0
                slider.isContinuous = false
                slider.minimumTrackTintColor = Self.accent
                slider.addAction(UIAction { [weak slider] _ in
                    if let s = slider { Self.touched(line, String(s.value)) }
                }, for: .valueChanged)
                slider.widthAnchor.constraint(equalToConstant: 220).isActive = true
                list.addArrangedSubview(row("\(p[1])  \(p[2])", slider))
            case "R" where p.count > 2:
                if p[2].isEmpty {
                    list.addArrangedSubview(label(p[1], .systemFont(ofSize: 17), Self.ink))
                } else {
                    let action = button(p[2], line, "")
                    action.widthAnchor.constraint(equalToConstant: 120).isActive = true
                    list.addArrangedSubview(row(p[1], action))
                }
            case "F": close = button(p[1], line, "", main: true)
            case "P": pause = button(p[1], line, "")
            case "X": leave = button(p[1], line, "")
            default: break
            }
        }
        for v in [pause, close, leave].compactMap({ $0 }) { bottom.addArrangedSubview(v) }
    }

    private func label(_ text: String, _ font: UIFont, _ color: UIColor) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = font
        l.textColor = color
        l.numberOfLines = 0
        return l
    }

    private func row(_ text: String, _ control: UIView) -> UIView {
        let name = label(text, .systemFont(ofSize: 17), Self.ink)
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        let r = UIStackView(arrangedSubviews: [name, control])
        r.spacing = 12
        r.alignment = .center
        r.isLayoutMarginsRelativeArrangement = true
        r.layoutMargins = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        r.backgroundColor = Self.panel
        r.layer.cornerRadius = 10
        return r
    }

    private func button(_ text: String, _ line: Int, _ value: String, main: Bool = false) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(text, for: .normal)
        b.titleLabel?.font = .boldSystemFont(ofSize: 16)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.setTitleColor(main ? Self.dark : Self.ink, for: .normal)
        b.backgroundColor = main ? Self.accent : Self.panel
        b.layer.cornerRadius = 10
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 42).isActive = true
        b.addAction(UIAction { _ in Self.touched(line, value) }, for: .touchUpInside)
        return b
    }
}
