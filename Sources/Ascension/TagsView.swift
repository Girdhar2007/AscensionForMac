import AscensionCore
import SwiftUI

/// Tags: drag one onto another to nest it; select one to change its name, colour and icon.
struct TagsView: View {
    let model: AppModel
    @State private var selection: UUID?

    var body: some View {
        let tags = model.tags
        ResponsiveScroll(minWidth: 520) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Tags").font(.largeTitle.weight(.semibold))
                    Spacer()
                    Menu {
                        Button("A–Z") { model.attempt { try model.store.sortTags(by: .name) } }
                        Button("Most used") { model.attempt { try model.store.sortTags(by: .usage) } }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                    .menuStyle(.borderlessButton).fixedSize().help("Sort")
                    Button {
                        model.attempt { selection = try model.store.addTag(name: "New tag").id }
                    } label: { Image(systemName: "plus") }
                    .help("New tag")
                }
                AdaptiveStack(threshold: 820, spacing: 20) {
                    VStack(spacing: 2) {
                        TopLevelDropZone(model: model)
                        ForEach(tags.flattened(includeArchived: true), id: \.tag.id) { item in
                            TagDropRow(model: model, tag: item.tag) {
                                HStack(spacing: 8) {
                                    Image(systemName: item.tag.icon).foregroundStyle(Color(hex: item.tag.colorHex))
                                        .frame(width: 20)
                                    Text(item.tag.name)
                                    if item.tag.archived { Image(systemName: "archivebox").foregroundStyle(.secondary) }
                                    Spacer()
                                }
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                .padding(.leading, CGFloat(item.depth) * 20)
                                .opacity(item.tag.archived ? 0.55 : 1)
                                .background(selection == item.tag.id ? Color.accentColor.opacity(0.22) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                            }
                            .onTapGesture { selection = item.tag.id }
                        }
                    }
                    .maxWidth(360, whenWiderThan: 820)
                    if let tag = tags.tag(selection) {
                        TagQuickEditor(model: model, tag: tag, onClose: nil)
                            .id(tag.id)
                            .frame(maxWidth: 460)
                    }
                }
            }
            .padding(24)
        }
        .onAppear { if selection == nil { selection = model.tags.flattened().first?.tag.id } }
    }
}
