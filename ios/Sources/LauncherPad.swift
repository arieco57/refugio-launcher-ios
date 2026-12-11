// A gamepad on the launcher: the page does the moving (window.refugioPad in web/), this reads the buttons.
// The Android side of this is LauncherActivity.dispatchKeyEvent.
import Foundation
import GameController

@MainActor
final class LauncherPad {
    private var timer: Timer?
    private var held: [String: Date] = [:]      // what is pressed, and when it acts again
    private let send: (String) -> Void

    private let onTV: () -> Bool

    init(onTV: @escaping () -> Bool, send: @escaping (String) -> Void) {
        self.onTV = onTV
        self.send = send
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
    }

    // a keyboard, only while the page is on the TV: on the iPhone's screen the page gets the keys itself
    private func keys() -> [(String, Bool)] {
        guard onTV(), let keyboard = GCKeyboard.coalesced?.keyboardInput else { return [] }
        func down(_ code: GCKeyCode) -> Bool { keyboard.button(forKeyCode: code)?.isPressed == true }
        return [("up", down(.upArrow)), ("down", down(.downArrow)), ("left", down(.leftArrow)), ("right", down(.rightArrow)),
                ("ok", down(.returnOrEnter)), ("back", down(.escape)), ("menu", down(.F3)),
                ("prev", down(.pageUp)), ("next", down(.pageDown))]
    }

    private func read() {
        var buttons = keys()
        if let pad = GCController.controllers().compactMap({ $0.extendedGamepad }).first {
            let x = pad.leftThumbstick.xAxis.value, y = pad.leftThumbstick.yAxis.value
            buttons += [
                ("up", pad.dpad.up.isPressed || y > 0.6), ("down", pad.dpad.down.isPressed || y < -0.6),
                ("left", pad.dpad.left.isPressed || x < -0.6), ("right", pad.dpad.right.isPressed || x > 0.6),
                (Settings.swapAB ? "back" : "ok", pad.buttonA.isPressed), (Settings.swapAB ? "ok" : "back", pad.buttonB.isPressed),
                ("prev", pad.leftShoulder.isPressed), ("next", pad.rightShoulder.isPressed),
                ("search", pad.buttonY.isPressed), ("menu", pad.buttonMenu.isPressed)]
        }
        // the same action from the keyboard and the gamepad counts once
        var pressed: [String: Bool] = [:]
        for (action, down) in buttons { pressed[action] = (pressed[action] ?? false) || down }
        held = held.filter { pressed[$0.key] == true }
        let now = Date()
        for (action, down) in pressed where down {
            if let again = held[action] {
                // only the directions repeat while held
                guard ["up", "down", "left", "right"].contains(action), now >= again else { continue }
                held[action] = now.addingTimeInterval(0.14)
            } else {
                held[action] = now.addingTimeInterval(0.4)
            }
            send(action)
        }
    }
}
