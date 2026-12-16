import SwiftUI

/// The shell owns navigation and the menu bar. Each module owns its state and observers.
@MainActor
protocol ToolkitModule: AnyObject {
    var id: String { get }
    var name: String { get }
    var symbol: String { get }
    func start()
    func stop()
    func makeView() -> AnyView
}
