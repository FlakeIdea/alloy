import SwiftUI
import AlloyCore

/// Asked when Play would start something in an environment that has Epic's new launcher, which can't show its window in
/// Alloy yet (`EpicLauncherPreview`, GitHub issue 4).
struct EpicPreviewQuestion: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content.alert("Remove Epic’s new launcher?",
                      isPresented: Binding(get: { model.epicPreviewChoice != nil }, set: { if !$0 { model.epicPreviewChoice = nil } }),
                      presenting: model.epicPreviewChoice) { choice in
            Button("Remove New Launcher") { model.removeEpicPreview(choice) }
            Button("Start Anyway") { model.keepEpicPreview(choice) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(EpicLauncherPreview.explanation)
        }
    }
}
