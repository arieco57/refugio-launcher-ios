import GameController

// A keyboard (and, for Stick Fight, a mouse) paired with the phone, added to the on-screen pad with each game's PC
// keys: the old Unity engines of Stick Fight and The Forest see no keyboard on iOS by themselves.
enum GameKeys {
    nonisolated(unsafe) private static var aimX: Float = 0
    nonisolated(unsafe) private static var aimY: Float = 0
    nonisolated(unsafe) private static var f3Held = false

    static func down(_ key: GCKeyCode) -> Bool {
        GCKeyboard.coalesced?.keyboardInput?.button(forKeyCode: key)?.isPressed == true
    }

    // true once per press of F3 (the options menu)
    static func menuPressed() -> Bool {
        let held = down(.F3)
        defer { f3Held = held }
        return held && !f3Held
    }

    // buttons: XInput bits; axes: lx, ly, rx, ry, lt, rt
    static func add(to buttons: inout Int32, _ axes: inout [Float]) {
        if GCKeyboard.coalesced != nil {
            let x: Float = (down(.keyD) || down(.rightArrow) ? 1 : 0) - (down(.keyA) || down(.leftArrow) ? 1 : 0)
            let y: Float = (down(.keyW) || down(.upArrow) ? 1 : 0) - (down(.keyS) || down(.downArrow) ? 1 : 0)
            if x != 0 { axes[0] = x }
            if y != 0 { axes[1] = y }
            let keys: [(GCKeyCode, Int32)] = StickFight.forest
                ? [(.spacebar, 0x1000), (.keyC, 0x2000), (.leftControl, 0x2000), (.keyE, 0x4000), (.keyI, 0x8000),
                   (.leftShift, 0x40), (.keyR, 0x80), (.keyL, 0x100), (.keyB, 0x200), (.escape, 0x10), (.keyG, 0x20),
                   (.one, 0x1), (.two, 0x4), (.three, 0x8), (.four, 0x2)]
                : [(.spacebar, 0x1000), (.keyW, 0x1000), (.upArrow, 0x1000), (.keyF, 0x8000), (.escape, 0x10)]
            for (key, bit) in keys where down(key) { buttons |= bit }
        }
        // Stick Fight's mouse: its movement turns the aim around the fighter, left hits, right blocks.
        // (The Forest asks for the mouse by itself: GameMouse.)
        guard !StickFight.forest, GCMouse.current != nil else { return }
        GameMouse.start()
        let mouse = GameMouse.take()
        aimX += mouse[0] * 0.02
        aimY -= mouse[1] * 0.02
        let length = (aimX * aimX + aimY * aimY).squareRoot()
        if length > 1 { aimX /= length; aimY /= length }
        if length > 0.2 { axes[2] = aimX; axes[3] = aimY }
        if Int(mouse[2]) & 1 != 0 { axes[5] = 1 }
        if Int(mouse[2]) & 2 != 0 { axes[4] = 1 }
    }
}
