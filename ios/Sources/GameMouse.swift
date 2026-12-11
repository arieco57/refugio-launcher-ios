import GameController

// A mouse paired with the phone, for games that look around with it: movement since the last call and the buttons.
enum GameMouse {
    nonisolated(unsafe) private static var x: Float = 0
    nonisolated(unsafe) private static var y: Float = 0
    nonisolated(unsafe) private static weak var watched: GCMouse?

    static func start() {
        guard let mouse = GCMouse.current, mouse !== watched else { return }
        watched = mouse
        mouse.mouseInput?.mouseMovedHandler = { _, dx, dy in
            x += dx
            y -= dy     // GameController counts up as positive, the game expects screen coordinates
        }
    }

    // {moved right, moved down, buttons: 1 left, 2 right}
    static func take() -> [Float] {
        defer { x = 0; y = 0 }
        let input = GCMouse.current?.mouseInput
        var buttons: Float = 0
        if input?.leftButton.isPressed == true { buttons += 1 }
        if input?.rightButton?.isPressed == true { buttons += 2 }
        return [x, y, buttons]
    }
}
