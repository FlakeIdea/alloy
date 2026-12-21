import Foundation

/// How a controller macOS sees reaches Windows games through Alloy's engine. Wine's controller driver (winebus) reads
/// controllers through SDL: Xbox controllers, and PlayStation DualShock 4 and DualSense controllers (engine patch 0023),
/// reach games as Xbox controllers, through XInput, the interface most games since 2006 use, and DirectInput. Other
/// pads SDL knows are mapped the same way; ones it doesn't know appear through DirectInput only, which older games and
/// Steam Input read. Checked on the engine without a controller connected; not yet tested with a real controller.
public enum GameControllers {
    public enum Reach: Equatable, Sendable {
        /// XInput and DirectInput: works in nearly every game with controller support.
        case xinput
        /// DirectInput only: works in games that read DirectInput, and in Steam games with Steam Input on.
        case directInput
    }

    /// From the controller's product category as macOS names it (`GCController.productCategory`).
    public static func reach(productCategory: String) -> Reach {
        let name = productCategory.lowercased()
        return ["xbox", "dualsense", "dualshock", "playstation", "ps4", "ps5"].contains { name.contains($0) }
            ? .xinput : .directInput
    }

    public static func summary(_ reach: Reach) -> String {
        switch reach {
        case .xinput: return "Games see it as an Xbox controller (XInput), which nearly every game with controller support reads. Steam Input isn’t needed for it."
        case .directInput: return "Games see it as a DirectInput controller. Older games read that; most newer ones only read Xbox controllers, so for a Steam game turn on “Steam overlay in games” in Alloy’s Settings and Steam Input in Steam (Steam ▸ Settings ▸ Controller): Steam Input works through the overlay."
        }
    }

    public static let help = "Connect a controller by USB or Bluetooth (System Settings ▸ Bluetooth), then open the Wine test to see exactly what games in this environment get and to try its buttons and sticks."
}
