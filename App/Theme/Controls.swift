import SwiftUI

/// Solid black on light, solid white on dark: the one main action of a screen.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.mono(.callout, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(Theme.background)
            .background(Color.primary.opacity(isEnabled ? 1 : 0.3), in: .rect(cornerRadius: Theme.radius))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect)
    }
}

/// A small outlined button.
struct ChipButtonStyle: ButtonStyle {
    var isSelected = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.mono(.footnote, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? Theme.background : .primary)
            .background(isSelected ? Color.primary : Theme.background, in: .rect(cornerRadius: 7))
            .overlay(Theme.hairline, in: .rect(cornerRadius: 7).stroke(lineWidth: 1))
            .opacity(configuration.isPressed || !isEnabled ? 0.5 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

extension ButtonStyle where Self == ChipButtonStyle {
    static var chip: ChipButtonStyle { ChipButtonStyle() }
    static func chip(selected: Bool) -> ChipButtonStyle { ChipButtonStyle(isSelected: selected) }
}

/// A titled box with a hairline border.
struct Card<Content: View, Accessory: View>: View {
    let title: String?
    let accessory: Accessory
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.title = title
        self.content = content()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                TwoSides {
                    Text(title)
                        .font(.mono(.footnote, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                } trailing: {
                    accessory
                }
                .frame(minHeight: 28)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Hairline()
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background, in: .rect(cornerRadius: Theme.radius))
        .overlay(Theme.hairline, in: .rect(cornerRadius: Theme.radius).stroke(lineWidth: 1))
    }
}

struct Hairline: View {
    var body: some View {
        Theme.hairline.frame(height: 1)
    }
}

/// Two columns of lines, or one above the other at the largest text sizes, which leave no room for two.
struct TwoSides<Leading: View, Trailing: View>: View {
    let alignment: VerticalAlignment
    let spacing: CGFloat
    let leading: Leading
    let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    init(alignment: VerticalAlignment = .center, spacing: CGFloat = 3, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.alignment = alignment
        self.spacing = spacing
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing) {
                leading
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: alignment, spacing: 12) {
                VStack(alignment: .leading, spacing: spacing) { leading }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: spacing) { trailing }
            }
        }
    }
}

/// The words above a form's section, in the app's font.
struct FormHeader: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.mono(.footnote, weight: .semibold)).textCase(nil)
    }
}

/// The words below it. The color is a fixed one: `.secondary` in a footer is a paler shade of a color
/// that's already pale.
struct FormFooter: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.mono(.caption))
            .foregroundStyle(Color.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
    }
}

/// A name and its value, side by side, or one above the other when they don't fit.
struct Fact<Value: View>: View {
    let name: String
    let value: Value

    init(_ name: String, @ViewBuilder value: () -> Value) {
        self.name = name
        self.value = value()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                label
                Spacer(minLength: 0)
                value.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                label
                value.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.mono(.footnote))
        .accessibilityElement(children: .combine)
    }

    private var label: some View {
        Text(name).foregroundStyle(.secondary)
    }
}

extension Fact where Value == Text {
    init(_ name: String, _ value: String) {
        self.init(name) { Text(value) }
    }
}

extension Color {
    static let failure = Color.red
}
