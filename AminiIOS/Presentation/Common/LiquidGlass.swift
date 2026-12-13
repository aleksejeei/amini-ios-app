import Foundation
import SwiftUI
import UIKit

enum LiquidGlassRuntime {
    static var usesSystemLiquidGlass: Bool {
        #if compiler(>=6.2)
        return ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
        #else
        return false
        #endif
    }

    static var usesCustomLiquidGlass: Bool {
        !usesSystemLiquidGlass
    }
}

struct LiquidGlassBackground: View {
    var cornerRadius: CGFloat
    var material: Material = .ultraThinMaterial
    var shadowOpacity: Double = 0.16
    var shadowRadius: CGFloat = 18
    var shadowY: CGFloat = 8
    var darkOverlayOpacity: Double = 0

    @Environment(\.colorScheme) private var colorScheme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        shape
            .fill(material)
            .overlay {
                shape.fill(surfaceGradient)
            }
            .overlay {
                if colorScheme == .dark && darkOverlayOpacity > 0 {
                    shape.fill(Color.black.opacity(darkOverlayOpacity))
                }
            }
            .overlay {
                shape.strokeBorder(strokeGradient, lineWidth: 1)
            }
            .compositingGroup()
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? min(shadowOpacity + 0.14, 0.48) : shadowOpacity),
                radius: shadowRadius,
                x: 0,
                y: shadowY
            )
    }

    private var surfaceGradient: LinearGradient {
        if colorScheme == .dark {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.12),
                    Color.white.opacity(0.04),
                    Color.accentColor.opacity(0.04),
                    Color.black.opacity(0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(0.24),
                Color.white.opacity(0.08),
                Color.accentColor.opacity(0.03),
                Color.black.opacity(0.03)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var strokeGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.32 : 0.55),
                Color.white.opacity(colorScheme == .dark ? 0.12 : 0.20),
                Color.black.opacity(colorScheme == .dark ? 0.18 : 0.06)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

private struct LiquidGlassSelectionBackground: View {
    var cornerRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        shape
            .fill(colorScheme == .dark ? Color.black.opacity(0.44) : Color.white.opacity(0.64))
            .overlay {
                shape.strokeBorder(
                    Color.white.opacity(colorScheme == .dark ? 0.10 : 0.34),
                    lineWidth: 1
                )
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.20 : 0.06),
                radius: 5,
                x: 0,
                y: 2
            )
    }
}

struct LiquidGlassButtonStyle: ButtonStyle {
    var circular = false
    var prominent = false

    @Environment(\.isEnabled) private var isEnabled

    private var foregroundColor: Color {
        if prominent { return .white }
        return circular ? .primary : .accentColor
    }

    private var cornerRadius: CGFloat {
        circular ? 20 : 19
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(circular ? Font.body.weight(.semibold) : Font.subheadline.weight(.medium))
            .padding(.horizontal, circular ? 0 : 10)
            .frame(width: circular ? 40 : nil, height: circular ? 40 : 38)
            .foregroundStyle(foregroundColor)
            .background {
                if prominent {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.92), Color.accentColor],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                        }
                        .shadow(color: Color.accentColor.opacity(0.24), radius: 8, x: 0, y: 3)
                } else {
                    LiquidGlassBackground(
                        cornerRadius: cornerRadius,
                        material: .thinMaterial,
                        shadowOpacity: 0.04,
                        shadowRadius: 5,
                        shadowY: 2
                    )
                }
            }
            .frame(width: circular ? 44 : nil, height: 44)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

private struct LiquidGlassTabItemButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(.spring(response: 0.24, dampingFraction: 0.74), value: configuration.isPressed)
    }
}

struct LiquidGlassTabBar<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    let systemImage: (Item) -> String

    @Namespace private var activeTabNamespace
    @Environment(\.colorScheme) private var colorScheme
    @State private var barWidth: CGFloat = 0

    init(
        items: [Item],
        selection: Binding<Item>,
        title: @escaping (Item) -> String,
        systemImage: @escaping (Item) -> String
    ) {
        self.items = items
        _selection = selection
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                Button {
                    select(item)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: systemImage(item))
                            .font(.system(size: 20, weight: .semibold))
                        Text(title(item))
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(selection == item ? Color.accentColor : Color.primary)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background {
                        if selection == item {
                            LiquidGlassSelectionBackground(cornerRadius: 26)
                                .matchedGeometryEffect(id: "activeTab", in: activeTabNamespace)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .buttonStyle(LiquidGlassTabItemButtonStyle())
                .accessibilityLabel(title(item))
                .accessibilityAddTraits(selection == item ? [.isSelected] : [])
            }
        }
        .padding(5)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: LiquidGlassTabBarWidthPreferenceKey.self, value: proxy.size.width)
            }
        }
        .onPreferenceChange(LiquidGlassTabBarWidthPreferenceKey.self) { width in
            barWidth = width
        }
        .liquidGlassSurface(
            cornerRadius: 28,
            material: .ultraThinMaterial,
            shadowOpacity: colorScheme == .dark ? 0.20 : 0.08,
            shadowRadius: 12,
            shadowY: 4
        )
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    selectItem(at: value.location.x)
                }
        )
    }

    private func selectItem(at xPosition: CGFloat) {
        guard barWidth > 0, !items.isEmpty else { return }
        let itemWidth = barWidth / CGFloat(items.count)
        let index = min(max(Int(xPosition / itemWidth), 0), items.count - 1)
        select(items[index])
    }

    private func select(_ item: Item) {
        guard selection != item else { return }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
            selection = item
        }
    }
}

private struct LiquidGlassTabBarWidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct LiquidGlassSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat
    var material: Material
    var shadowOpacity: Double
    var shadowRadius: CGFloat
    var shadowY: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular, in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content.background {
            LiquidGlassBackground(
                cornerRadius: cornerRadius,
                material: material,
                shadowOpacity: shadowOpacity,
                shadowRadius: shadowRadius,
                shadowY: shadowY
            )
        }
    }
}

extension View {
    func liquidGlassSurface(
        cornerRadius: CGFloat,
        material: Material = .ultraThinMaterial,
        shadowOpacity: Double = 0.16,
        shadowRadius: CGFloat = 18,
        shadowY: CGFloat = 8
    ) -> some View {
        modifier(
            LiquidGlassSurfaceModifier(
                cornerRadius: cornerRadius,
                material: material,
                shadowOpacity: shadowOpacity,
                shadowRadius: shadowRadius,
                shadowY: shadowY
            )
        )
    }

    @ViewBuilder
    func liquidGlassNavigationBar() -> some View {
        if LiquidGlassRuntime.usesCustomLiquidGlass {
            toolbarBackground(.hidden, for: .navigationBar)
        } else {
            self
        }
    }

    @ViewBuilder
    func liquidGlassToolbarButton(circular: Bool = false, prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                self
            }
        } else {
            buttonStyle(LiquidGlassButtonStyle(circular: circular, prominent: prominent))
        }
        #else
        buttonStyle(LiquidGlassButtonStyle(circular: circular, prominent: prominent))
        #endif
    }
}

enum LiquidGlassAppearance {
    static func configure() {
        guard LiquidGlassRuntime.usesCustomLiquidGlass else { return }

        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundEffect = nil
        appearance.backgroundColor = UIColor.clear
        appearance.shadowColor = UIColor.clear
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        appearance.largeTitleTextAttributes = [.foregroundColor: UIColor.label]

        let navigationBar = UINavigationBar.appearance()
        navigationBar.standardAppearance = appearance
        navigationBar.compactAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
    }
}
