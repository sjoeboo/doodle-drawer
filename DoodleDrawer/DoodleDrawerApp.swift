import SwiftUI

@main
struct DoodleDrawerApp: App {
    @State private var editor: EditorModel?
    @State private var problem: String?
    private let store = DoodleStore()

    var body: some Scene {
        WindowGroup {
            Group {
                if let editor {
                    EditorView(model: editor) {
                        await editor.close()
                        // Stay put if saving failed, rather than losing the picture.
                        if editor.saveProblem == nil { self.editor = nil }
                    }
                } else {
                    GalleryView(store: store, open: open)
                }
            }
            .tint(.purple)
            .preferredColorScheme(.light)
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .alert("Oh no!", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(problem ?? "") }
        }
    }

    private func open(_ id: UUID?) {
        guard let id else {
            editor = EditorModel(store: store)
            return
        }
        Task {
            do { editor = try EditorModel(store: store, loaded: await store.load(id)) }
            catch { problem = "That doodle couldn't be opened. \(error.localizedDescription)" }
        }
    }
}
