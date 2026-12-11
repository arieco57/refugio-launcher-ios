import UIKit

// The gear at the top right of the phone while a game runs, also when the picture is on a TV: it opens the game's
// menu (Recomp Common/overlay/RecompUI.cs), where the game can be paused or left.
final class GameGear: UIButton {
    private static var view: GameGear?
    private static var asked = false

    // asked by the game every frame: true once per tap
    static func take() -> Bool {
        place()
        if GameKeys.menuPressed() { asked = true }
        defer { asked = false }
        return asked
    }

    // follows the phone's window and stays above the touch controls
    private static func place() {
        guard let window = ExternalScreen.shared.phone ?? UIApplication.shared.windows.first(where: { $0.isKeyWindow })
        else { return }
        let gear = view ?? GameGear(type: .custom)
        if view == nil {
            view = gear
            let image = UIImage(systemName: "gearshape.fill",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
            gear.setImage(image, for: .normal)
            gear.tintColor = .white
            gear.backgroundColor = UIColor.black.withAlphaComponent(0.45)
            gear.layer.cornerRadius = 20
            gear.accessibilityLabel = "Opciones"
            gear.addTarget(gear, action: #selector(tapped), for: .touchUpInside)
        }
        let safe = window.safeAreaInsets
        gear.frame = CGRect(x: window.bounds.width - max(safe.right, 8) - 44, y: max(safe.top, 8), width: 40, height: 40)
        if gear.superview !== window || window.subviews.last !== gear { window.addSubview(gear) }
    }

    // with the game on a TV the menu comes to the phone by itself (ExternalScreen.menu)
    @objc private func tapped() { GameGear.asked = true }
}
