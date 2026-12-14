import SwiftUI
import UIKit

/// The whole visual system: system type, one accent, orange only for missing.
enum Theme {
    static let pageBackground = Color(.systemGroupedBackground)
    static let missing = Color.orange
    static let placeholderFill = Color(.tertiarySystemFill)
}

/// An item's photo, or a quiet monogram when there isn't one.
struct ItemThumb: View {
    let item: Item
    var size: CGFloat = 44
    var useFullPhoto = false

    var body: some View {
        let data = useFullPhoto ? (item.photoData ?? item.thumbnailData) : (item.thumbnailData ?? item.photoData)
        Monogram(name: item.name, imageData: data, size: size)
            .overlay(alignment: .topTrailing) {
                if item.isMissing {
                    Circle()
                        .fill(Theme.missing)
                        .frame(width: max(size * 0.2, 8), height: max(size * 0.2, 8))
                        .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5))
                        .offset(x: 2, y: -2)
                }
            }
    }
}

/// A photo if there is one, otherwise the first letter of the name.
struct Monogram: View {
    let name: String
    var imageData: Data?
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            if let imageData, let image = UIImage(data: imageData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Theme.placeholderFill
                Text(initial)
                    .font(.system(size: size * 0.4, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }

    private var initial: String {
        name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "·"
    }
}

/// One-line item row: thumb, name, where it is.
struct ItemRow: View {
    let item: Item
    var showsLocation = true

    var body: some View {
        HStack(spacing: 12) {
            ItemThumb(item: item, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if item.isMissing {
                Text(item.isBundle ? "\(item.missingCount) missing" : "Missing")
                    .font(.subheadline)
                    .foregroundStyle(Theme.missing)
            } else if item.isBundle {
                Text("\(item.quantity)")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private var detail: String? {
        var parts: [String] = []
        if showsLocation { parts.append(item.locationText) }
        if item.isBundle, item.isMissing { parts.append("\(item.presentCount) of \(item.quantity)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A plain label for a destination: "Home › Closet".
struct Breadcrumb: View {
    let parts: [(String, Bool)]   // (name, isNew)

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 {
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }
                Text(part.0).lineLimit(1)
                if part.1 {
                    Text("new")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Theme.placeholderFill, in: Capsule())
                }
            }
        }
    }
}

/// A selectable chip, neutral unless chosen.
struct Chip: View {
    let text: String
    var selected = false

    var body: some View {
        Text(text)
            .font(.subheadline)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.accentColor : Theme.placeholderFill, in: Capsule())
    }
}

extension View {
    /// Light tap feel for confirmations.
    func successHaptic<T: Equatable>(trigger: T) -> some View {
        sensoryFeedback(.success, trigger: trigger)
    }
}
