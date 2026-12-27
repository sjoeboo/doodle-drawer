import SwiftUI

struct LayersPanel: View {
    let model: EditorModel
    @State private var deleting: Int?

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Layers").font(.system(.title3, design: .rounded, weight: .bold))
                Spacer()
                Button(action: model.addLayer) { Label("Add layer", systemImage: "plus.circle.fill") }
                    .font(.system(.headline, design: .rounded))
            }
            ScrollView {
                VStack(spacing: 6) {
                    // The top of the list is the top of the picture.
                    ForEach(Array(model.layers.enumerated()).reversed(), id: \.element.id) { index, layer in
                        row(index, layer)
                    }
                }
            }
            .frame(maxHeight: 400)
            if model.layers.indices.contains(model.activeIndex) {
                HStack {
                    Text("How solid").font(.system(.caption, design: .rounded)).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { model.layers[model.activeIndex].opacity }, set: model.setLayerOpacity), in: 0...1) {
                        Text("How solid the layer is")
                    } onEditingChanged: { if !$0 { model.finishLayerOpacity() } }
                }
            }
        }
        .padding(16)
        .frame(width: 340)
        .confirmationDialog("Delete this layer?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { index in
            Button("Delete", role: .destructive) { model.deleteLayer(index) }
        }
    }

    private func row(_ index: Int, _ layer: LayerInfo) -> some View {
        let isActive = index == model.activeIndex
        return HStack(spacing: 10) {
            Button { model.toggleLayer(index) } label: {
                Image(systemName: layer.isVisible ? "eye.fill" : "eye.slash").frame(width: 34, height: 44)
            }
            .accessibilityLabel(layer.isVisible ? "Hide \(layer.name)" : "Show \(layer.name)")
            Button { model.selectLayer(index) } label: {
                HStack {
                    Group {
                        if let image = model.thumbnail(layer) { Image(uiImage: image).resizable().scaledToFit().background(.white) } else { Color.white }
                    }
                    .frame(width: 72, height: 54)
                    .background(.black.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.15)))
                    Text(layer.name).font(.system(.body, design: .rounded, weight: isActive ? .bold : .regular))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(layer.name)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            Menu {
                Button("Move up", systemImage: "arrow.up") { model.moveLayer(from: index, to: index + 1) }
                    .disabled(index == model.layers.count - 1)
                Button("Move down", systemImage: "arrow.down") { model.moveLayer(from: index, to: index - 1) }
                    .disabled(index == 0)
                Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicateLayer(index) }
                Button("Merge down", systemImage: "arrow.down.to.line") { model.mergeDown(index) }
                    .disabled(index == 0)
                Button("Clear", systemImage: "eraser") { model.clearLayer(index) }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = index }
                    .disabled(model.layers.count == 1)
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 40, height: 44)
            }
            .accessibilityLabel("More for \(layer.name)")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.purple)
        .padding(6)
        .background(isActive ? Color.purple.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 12))
    }
}
