import SwiftUI
import AlloyCore

/// Asked when Play would start a game with another engine than its environment's (`EngineChange`): the player can
/// go ahead, knowing what can go wrong.
struct EngineChangeQuestion: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content.alert(model.engineChangeChoice?.title ?? "",
                      isPresented: Binding(get: { model.engineChangeChoice != nil }, set: { if !$0 { model.engineChangeChoice = nil } }),
                      presenting: model.engineChangeChoice) { choice in
            Button("Run Anyway") { model.acceptEngineChange(choice) }
            Button("Cancel", role: .cancel) {}
        } message: { choice in
            Text(choice.message)
        }
    }
}
