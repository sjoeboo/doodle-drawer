import SwiftUI

struct GalleryView: View {
    let store: DoodleStore
    /// Starts a new doodle, on a tall page or a wide one.
    let create: (Bool) -> Void
    let open: (UUID) -> Void

    @State private var doodles: [DoodleSummary] = []
    @State private var deleting: DoodleSummary?
    @State private var deleteProblem: String?

    var body: some View {
        // A new page is the same way up as the iPad.
        GeometryReader { g in gallery(isTall: g.size.height > g.size.width) }
            .background(Color(red: 0.96, green: 0.95, blue: 0.99).ignoresSafeArea())
            .task { doodles = await store.list() }
            .alert("Throw this doodle away?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                   presenting: deleting) { doodle in
                Button("Throw away", role: .destructive) { delete(doodle) }
                Button("Keep it", role: .cancel) {}
            } message: { _ in Text("You can't get it back.") }
            .alert("Oh no!", isPresented: Binding(get: { deleteProblem != nil }, set: { if !$0 { deleteProblem = nil } })) {
                Button("OK") {}
            } message: { Text(deleteProblem ?? "") }
    }

    private func gallery(isTall: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("My Doodle Drawer").font(.system(size: 40, weight: .heavy, design: .rounded)).foregroundStyle(.purple)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 20)], spacing: 20) {
                    Button { create(isTall) } label: {
                        VStack(spacing: 10) {
                            Image(systemName: "plus").font(.system(size: 48, weight: .bold))
                            Text("New doodle").font(.system(.title3, design: .rounded, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .aspectRatio(4 / 3, contentMode: .fit)
                        .background(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 20))
                    }
                    .accessibilityLabel("New doodle")
                    ForEach(doodles, content: card)
                }
                .buttonStyle(.plain)
            }
            .padding(30)
        }
    }

    private func card(_ doodle: DoodleSummary) -> some View {
        Button { open(doodle.id) } label: {
            // Every card is the same size; a tall page sits in the middle of its card.
            Color(red: 0.87, green: 0.85, blue: 0.92)
                .overlay {
                    if let image = doodle.thumbnail { Image(uiImage: image).resizable().scaledToFit() } else { Color.white }
                }
                .aspectRatio(4 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .shadow(color: .purple.opacity(0.2), radius: 6, y: 3)
        }
        .accessibilityLabel("Doodle from \(doodle.modified.formatted(date: .abbreviated, time: .shortened))")
        .overlay(alignment: .topTrailing) {
            Button { deleting = doodle } label: {
                Image(systemName: "trash.circle.fill").font(.system(size: 30))
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .purple.opacity(0.6))
                    .padding(8)
            }
            .accessibilityLabel("Throw away")
        }
    }

    private func delete(_ doodle: DoodleSummary) {
        Task {
            do { try await store.delete(doodle.id) } catch { deleteProblem = "It couldn't be thrown away. \(error.localizedDescription)" }
            doodles = await store.list()
        }
    }
}
