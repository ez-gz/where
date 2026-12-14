import SwiftUI
import UIKit

/// The visual system: a warm paper ground, white cards, pastel category
/// tiles and one tomato accent (which also marks anything missing).
/// Every colour has a dark-mode partner.
enum Theme {
    static let ground = Color(light: 0xF6F2EC, dark: 0x13110F)
    static let surface = Color(light: 0xFFFFFF, dark: 0x1F1C19)
    static let inset = Color(light: 0xEFE9E0, dark: 0x2B2723)
    static let hairline = Color(light: 0xE7E0D6, dark: 0x332F2A)
    static let ink = Color(light: 0x1B1A17, dark: 0xF4F0EA)
    static let secondaryInk = Color(light: 0x716B62, dark: 0xA59E94)
    static let accent = Color(light: 0xE8462A, dark: 0xFF6448)

    static let missing = accent
    static let pageBackground = ground
    static let placeholderFill = inset

    static func display(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension Color {
    /// A colour that switches with light and dark mode.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

/// A category's icon on its pastel tile. Used wherever there's no photo.
struct CategoryTile: View {
    let category: ItemCategory
    var size: CGFloat = 44
    var dimmed = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(dimmed ? Theme.inset : category.pastel)
            Text(category.emoji)
                .font(.system(size: size * 0.52))
                .opacity(dimmed ? 0.45 : 1)
                .grayscale(dimmed ? 1 : 0)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// An item's photo, or its category tile when there isn't one.
struct ItemThumb: View {
    let item: Item
    var size: CGFloat = 44
    var useFullPhoto = false

    var body: some View {
        let data = useFullPhoto ? (item.photoData ?? item.thumbnailData) : (item.thumbnailData ?? item.photoData)
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                    .opacity(item.isFullyMissing ? 0.5 : 1)
            } else {
                CategoryTile(category: item.category, size: size, dimmed: item.isFullyMissing)
            }
        }
        .overlay(alignment: .topTrailing) {
            if item.isMissing {
                Circle()
                    .fill(Theme.missing)
                    .frame(width: max(size * 0.18, 9), height: max(size * 0.18, 9))
                    .overlay(Circle().strokeBorder(Theme.surface, lineWidth: 2))
                    .offset(x: 3, y: -3)
            }
        }
    }
}

/// A small filled tag, like "2 missing".
struct Tag: View {
    let text: String
    var filled = true

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(filled ? Color.white : Theme.missing)
            .background(filled ? Theme.missing : Theme.missing.opacity(0.12), in: Capsule())
    }
}

/// Dense item row: tile, name, where it is, and its count or missing tag.
struct ItemRow: View {
    let item: Item
    var showsLocation = true

    var body: some View {
        HStack(spacing: 12) {
            ItemThumb(item: item, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(item.hasLocation ? Theme.secondaryInk : Theme.missing)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var trailing: some View {
        if item.isFullyMissing {
            Tag(text: "Missing")
        } else if item.isMissing {
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(item.presentCount)/\(item.quantity)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
                Tag(text: "\(item.missingCount) missing", filled: false)
            }
        } else if item.isBundle {
            Text("×\(item.quantity)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryInk)
        }
    }

    private var detail: String? {
        showsLocation ? item.locationText : nil
    }
}

/// Roomier card for categories with only a few things in them.
struct ItemCard: View {
    let item: Item

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                ZStack(alignment: .bottomLeading) {
                    ItemThumb(item: item, size: geo.size.width, useFullPhoto: true)
                    if item.isMissing, !item.isFullyMissing {
                        Tag(text: "\(item.missingCount) missing").padding(10)
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if item.isBundle {
                        Text(item.isMissing ? "\(item.presentCount)/\(item.quantity)" : "×\(item.quantity)")
                            .font(.footnote.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondaryInk)
                    }
                }
                Text(item.isFullyMissing ? "Missing" : item.locationText)
                    .font(.footnote)
                    .foregroundStyle(item.isFullyMissing || !item.hasLocation ? Theme.missing : Theme.secondaryInk)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// A plain label for a destination: "Home › Closet".
struct Breadcrumb: View {
    let parts: [(String, Bool)]   // (name, isNew)

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 {
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Theme.secondaryInk)
                }
                Text(part.0).fontWeight(.semibold).lineLimit(1)
                if part.1 {
                    Text("new")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.accent.opacity(0.12), in: Capsule())
                }
            }
        }
    }
}

/// A selectable chip: ink when chosen, soft otherwise.
struct Chip: View {
    let text: String
    var selected = false
    var count: Int? = nil

    var body: some View {
        HStack(spacing: 5) {
            Text(text).lineLimit(1)
            if let count {
                Text("\(count)").monospacedDigit().opacity(0.6)
            }
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .foregroundStyle(selected ? Theme.ground : Theme.ink)
        .background(selected ? Theme.ink : Theme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? Color.clear : Theme.hairline))
    }
}

/// Round icon button used in the home header.
struct RoundIconButton: View {
    let systemImage: String
    let label: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : Theme.ink)
                .frame(width: 44, height: 44)
                .background(prominent ? Theme.accent : Theme.surface, in: Circle())
                .overlay(Circle().strokeBorder(prominent ? Color.clear : Theme.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Section title in the big rounded type.
struct SectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Theme.display(22, .bold))
                .foregroundStyle(Theme.ink)
            Spacer()
            trailing()
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryInk)
        }
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        self.trailing = { EmptyView() }
    }
}

extension View {
    /// Light tap feel for confirmations.
    func successHaptic<T: Equatable>(trigger: T) -> some View {
        sensoryFeedback(.success, trigger: trigger)
    }

    /// A white rounded card on the paper ground.
    func surfaceCard(padding: CGFloat = 16, radius: CGFloat = 22) -> some View {
        self
            .padding(padding)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Lists and forms on the warm ground instead of system grey.
    func paperBackground() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
    }
}
