import SwiftUI
import UIKit

enum Theme {
    static let corner: CGFloat = 20
    static let smallCorner: CGFloat = 14
    static let cardBackground = Color(.secondarySystemGroupedBackground)
    static let pageBackground = Color(.systemGroupedBackground)
}

/// Rounded card container used across the app.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

/// An item's photo, or its category emoji on a tinted tile.
struct ItemThumb: View {
    let item: Item
    var size: CGFloat = 52
    var useFullPhoto = false

    var body: some View {
        let data = useFullPhoto ? (item.photoData ?? item.thumbnailData) : (item.thumbnailData ?? item.photoData)
        ZStack {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                item.category.tint.opacity(0.16)
                Text(item.category.emoji)
                    .font(.system(size: size * 0.5))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if item.isFullyMissing {
                Image(systemName: "questionmark.circle.fill")
                    .font(.system(size: max(size * 0.28, 12)))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .orange)
                    .offset(x: 4, y: -4)
            }
        }
    }
}

/// One-line item row: thumb, name, location, counts.
struct ItemRow: View {
    let item: Item

    var body: some View {
        HStack(spacing: 12) {
            ItemThumb(item: item, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                    if item.isBundle {
                        Text("×\(item.quantity)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 4) {
                    if item.isMissing {
                        Text(item.isBundle ? "\(item.missingCount) missing" : "Missing")
                            .foregroundStyle(.orange)
                            .fontWeight(.semibold)
                        Text("·").foregroundStyle(.tertiary)
                    }
                    Text(item.locationText).foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// A capsule label: "Grandparents' house", "new".
struct Pill: View {
    let text: String
    var systemImage: String?
    var emoji: String?
    var tint: Color = .accentColor
    var filled = false

    var body: some View {
        HStack(spacing: 5) {
            if let emoji { Text(emoji) }
            if let systemImage { Image(systemName: systemImage) }
            Text(text).lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(filled ? .white : tint)
        .background(filled ? tint : tint.opacity(0.14), in: Capsule())
    }
}

struct EmptyHint: View {
    let emoji: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Text(emoji).font(.system(size: 44))
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

extension View {
    /// Light tap feel for confirmations.
    func successHaptic<T: Equatable>(trigger: T) -> some View {
        sensoryFeedback(.success, trigger: trigger)
    }
}
