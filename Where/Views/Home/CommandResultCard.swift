import SwiftUI
import SwiftData

/// Shows what a sentence meant, and asks before changing anything.
@MainActor
struct CommandResultCard: View {
    let command: WhereCommand
    let input: String
    @Binding var editor: EditorRoute?
    var onDone: () -> Void

    @Environment(\.modelContext) private var context
    @AppStorage("currentPlaceUID") private var currentPlaceUID = ""
    @State private var chosenItem: UUID?
    @State private var doneMessage: String?
    @State private var successCount = 0

    private var engine: CommandEngine { CommandEngine(context: context, currentPlaceUID: currentPlaceUID) }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                if let doneMessage {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
                        Text(doneMessage).font(.body.weight(.semibold))
                        Spacer()
                        closeButton
                    }
                } else {
                    content
                }
            }
        }
        .successHaptic(trigger: successCount)
    }

    @ViewBuilder
    private var content: some View {
        let engine = self.engine
        switch command {
        case let .place(p):
            placementView(p, engine: engine)
        case let .find(query, ids, category):
            findView(query: query, items: ids.compactMap(engine.item), category: category)
        case let .count(query, category, ids, total, placeID):
            countView(query: query, category: category, items: ids.compactMap(engine.item), total: total, place: engine.place(placeID))
        case let .list(destination, _):
            listView(place: engine.place(destination.placeID), spot: engine.spot(destination.spotID), needsHere: destination.needsCurrentPlace, engine: engine)
        case let .missing(target, count, phrase):
            statusView(title: "Mark as missing", target: target, count: count, phrase: phrase, verb: "Mark missing", tint: .orange, engine: engine) {
                let changed = engine.markMissing(target, count: count)
                return changed.count == 1 ? "\(changed[0].name) is on your missing list." : "\(changed.count) items marked missing."
            }
        case let .found(target, count, phrase):
            statusView(title: "Found it?", target: target, count: count, phrase: phrase, verb: "Mark found", tint: .green, engine: engine) {
                let changed = engine.markFound(target, count: count)
                return changed.count == 1 ? "Glad \(changed[0].name) turned up." : "\(changed.count) items found."
            }
        case let .delete(target, phrase):
            statusView(title: "Delete for good?", target: target, count: nil, phrase: phrase, verb: "Delete", tint: .red, engine: engine) {
                let n = engine.resolve(target).count
                engine.delete(target)
                return n == 1 ? "Deleted." : "Deleted \(n) items."
            }
        case .listMissing:
            simpleList(title: "Missing", items: engine.items.filter(\.isMissing), empty: "Nothing's missing. Nice.")
        case .listUnplaced:
            simpleList(title: "Unplaced", items: engine.items.filter { !$0.hasLocation }, empty: "Everything has a place.")
        case .unknown, .empty:
            unknownView
        }
    }

    // MARK: Placement

    @ViewBuilder
    private func placementView(_ p: Placement, engine: CommandEngine) -> some View {
        let destination = destinationPills(p.destination, engine: engine)
        switch p.item {
        case let .existing(id, alternatives):
            let selected = engine.item(chosenItem ?? id)
            HStack(spacing: 12) {
                if let selected { ItemThumb(item: selected, size: 56) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Move").font(.caption.weight(.bold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Text(selected?.name ?? p.itemPhrase).font(.title3.weight(.bold))
                    if let selected, selected.hasLocation {
                        Text("Now: \(selected.locationText)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                closeButton
            }
            if !alternatives.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("Or:").font(.subheadline).foregroundStyle(.secondary)
                        ForEach([id] + alternatives, id: \.self) { option in
                            if let item = engine.item(option) {
                                Button { chosenItem = option } label: {
                                    Pill(text: item.name, tint: .accentColor, filled: (chosenItem ?? id) == option)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            destination
            if let q = p.quantity, let selected, selected.isBundle, q < selected.quantity {
                Text("Moves \(q) of \(selected.quantity) into a separate bundle there.").font(.footnote).foregroundStyle(.secondary)
            }
            confirmRow(p.destination.needsCurrentPlace, verb: "Move") {
                engine.apply(p, chosenItem: chosenItem)
                return "\(engine.item(chosenItem ?? id)?.name ?? "It") is at \(engine.item(chosenItem ?? id)?.locationText ?? "the new spot")."
            }

        case let .new(name, category):
            HStack(spacing: 12) {
                ZStack {
                    category.tint.opacity(0.16)
                    Text(category.emoji).font(.system(size: 28))
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("New item").font(.caption.weight(.bold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Text(name).font(.title3.weight(.bold))
                    Text(p.quantity.map { "\($0) · \(category.title)" } ?? category.title)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                closeButton
            }
            destination
            HStack {
                Button("Add details") {
                    editor = EditorRoute(mode: .create(ItemDraft(name: name, category: category, quantity: p.quantity, destination: p.destination)))
                    onDone()
                }
                .buttonStyle(.bordered)
                Spacer()
                Button {
                    engine.apply(p)
                    finish("Added \(name).")
                } label: {
                    Text("Add").frame(minWidth: 72)
                }
                .buttonStyle(.borderedProminent)
                .disabled(p.destination.needsCurrentPlace)
            }
            .controlSize(.large)
            if p.destination.needsCurrentPlace { hereHint }

        case let .category(category):
            let affected = engine.items.filter { $0.category == category }
            HStack {
                Text(category.emoji).font(.system(size: 34))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Move all").font(.caption.weight(.bold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Text("\(category.title) (\(affected.count))").font(.title3.weight(.bold))
                }
                Spacer()
                closeButton
            }
            destination
            confirmRow(p.destination.needsCurrentPlace, verb: "Move all") {
                engine.apply(p)
                return "Moved \(affected.count) \(category.title.lowercased())."
            }
        }
    }

    @ViewBuilder
    private func destinationPills(_ d: Destination, engine: CommandEngine) -> some View {
        let place = engine.place(d.placeID)
        HStack(spacing: 6) {
            Image(systemName: "arrow.turn.down.right").foregroundStyle(.tertiary)
            if d.needsCurrentPlace {
                Pill(text: "Here", systemImage: "location.fill")
            }
            if let place {
                Pill(text: place.name, emoji: place.emoji)
            } else if let name = d.newPlaceName {
                Pill(text: "\(name) · new place", emoji: PlaceEmoji.guess(name), tint: .purple)
            }
            if let spot = engine.spot(d.spotID) {
                Pill(text: spot.name, tint: .secondary)
            } else if let name = d.newSpotName {
                Pill(text: "\(name) · new spot", tint: .purple)
            }
        }
    }

    private var hereHint: some View {
        Text("Pick where you are at the top of the screen, then try again.")
            .font(.footnote).foregroundStyle(.orange)
    }

    private func confirmRow(_ needsHere: Bool, verb: String, action: @escaping () -> String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if needsHere { hereHint }
            HStack {
                Button("Cancel", action: onDone).buttonStyle(.bordered)
                Spacer()
                Button { finish(action()) } label: { Text(verb).frame(minWidth: 72) }
                    .buttonStyle(.borderedProminent)
                    .disabled(needsHere)
            }
            .controlSize(.large)
        }
    }

    // MARK: Find

    @ViewBuilder
    private func findView(query: String, items: [Item], category: ItemCategory?) -> some View {
        if let only = items.first, items.count == 1 {
            HStack(alignment: .top, spacing: 14) {
                ItemThumb(item: only, size: 96, useFullPhoto: true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(only.name).font(.title3.weight(.bold))
                    if only.isFullyMissing {
                        Pill(text: "Missing", systemImage: "questionmark", tint: .orange)
                    }
                    if let place = only.place {
                        Text("\(place.emoji) \(place.name)").font(.title2.weight(.heavy))
                    }
                    if let spot = only.spot {
                        Text(spot.name).font(.headline).foregroundStyle(.secondary)
                    }
                    if !only.hasLocation {
                        Text("Unplaced. Tap to give it a place.").foregroundStyle(.secondary)
                    }
                    if only.isBundle {
                        Text(only.countText).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                closeButton
            }
            .contentShape(Rectangle())
            .onTapGesture { editor = EditorRoute(mode: .edit(only)) }
        } else if items.isEmpty {
            HStack {
                Text("Nothing called “\(query)” yet.").font(.headline)
                Spacer()
                closeButton
            }
            Button {
                let guess = WhereParser(index: ParserIndex()).inferCategory(TextKit.contentStems(query)) ?? .otherClothing
                var draft = ItemDraft()
                draft.name = TextKit.sentenceCase(TextKit.words(query))
                draft.category = guess
                editor = EditorRoute(mode: .create(draft))
                onDone()
            } label: { Label("Add it", systemImage: "plus") }
            .buttonStyle(.bordered)
        } else {
            HStack {
                Text(category.map { "\($0.emoji) \($0.title)" } ?? "Matches for “\(query)”").font(.headline)
                Spacer()
                closeButton
            }
            groupedByPlace(items)
        }
    }

    // MARK: Count

    @ViewBuilder
    private func countView(query: String, category: ItemCategory?, items: [Item], total: Int, place: Place?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(total)").font(.system(size: 56, weight: .heavy, design: .rounded)).contentTransition(.numericText())
            VStack(alignment: .leading) {
                Text(category?.title.lowercased() ?? (query.isEmpty ? "things" : query)).font(.title3.weight(.semibold))
                if let place { Text("at \(place.name)").foregroundStyle(.secondary) }
            }
            Spacer()
            closeButton
        }
        let missing = items.reduce(0) { $0 + $1.missingCount }
        if missing > 0 {
            Text("Plus \(missing) missing.").font(.subheadline).foregroundStyle(.orange)
        }
        if !items.isEmpty { groupedByPlace(items) }
    }

    // MARK: List

    @ViewBuilder
    private func listView(place: Place?, spot: Spot?, needsHere: Bool, engine: CommandEngine) -> some View {
        let items = engine.items.filter { item in
            if let spot { return item.spot?.uid == spot.uid }
            if let place { return item.place?.uid == place.uid }
            return false
        }
        HStack {
            Text(spot.map { "\(place?.emoji ?? "📍") \(place?.name ?? "") · \($0.name)" } ?? place.map { "\($0.emoji) \($0.name)" } ?? "Here")
                .font(.headline)
            Spacer()
            closeButton
        }
        if needsHere {
            hereHint
        } else if items.isEmpty {
            Text("Nothing filed there yet.").foregroundStyle(.secondary)
        } else {
            itemList(items)
        }
    }

    // MARK: Missing / found / delete

    @ViewBuilder
    private func statusView(title: String, target: ItemTarget, count: Int?, phrase: String, verb: String, tint: Color, engine: CommandEngine, action: @escaping () -> String) -> some View {
        let items = engine.resolve(target)
        HStack {
            Text(title).font(.headline)
            Spacer()
            closeButton
        }
        itemList(items)
        if let count, items.count == 1, items[0].isBundle {
            Text("\(count) of \(items[0].quantity)").font(.subheadline).foregroundStyle(.secondary)
        }
        HStack {
            Button("Cancel", action: onDone).buttonStyle(.bordered)
            Spacer()
            Button { finish(action()) } label: { Text(verb).frame(minWidth: 72) }
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .disabled(items.isEmpty)
        }
        .controlSize(.large)
    }

    @ViewBuilder
    private func simpleList(title: String, items: [Item], empty: String) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            closeButton
        }
        if items.isEmpty {
            Text(empty).foregroundStyle(.secondary)
        } else {
            itemList(items)
        }
    }

    private var unknownView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("I didn't catch that").font(.headline)
                Spacer()
                closeButton
            }
            Text("Try “my trench coat is at grandma's”, “where's my trench coat?”, “how many socks do I have?” or “I lost 2 pairs of black socks”.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Shared bits

    private func itemList(_ items: [Item]) -> some View {
        VStack(spacing: 10) {
            ForEach(items) { item in
                Button { editor = EditorRoute(mode: .edit(item)) } label: { ItemRow(item: item) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func groupedByPlace(_ items: [Item]) -> some View {
        let groups = Dictionary(grouping: items) { $0.place?.name ?? "Unplaced" }
        let keys = groups.keys.sorted()
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(keys, id: \.self) { key in
                VStack(alignment: .leading, spacing: 8) {
                    Text(key).font(.caption.weight(.bold)).foregroundStyle(.secondary).textCase(.uppercase)
                    itemList(groups[key] ?? [])
                }
            }
        }
    }

    private var closeButton: some View {
        Button(action: onDone) {
            Image(systemName: "xmark.circle.fill")
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }

    private func finish(_ message: String) {
        successCount += 1
        withAnimation(.snappy) { doneMessage = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { onDone() }
    }
}
