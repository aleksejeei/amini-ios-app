import Foundation
import SwiftUI
import UIKit

enum LiquidGlassRuntime {
    static var usesSystemLiquidGlass: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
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
                    Color.white.opacity(0.18),
                    Color.white.opacity(0.06),
                    Color.accentColor.opacity(0.05),
                    Color.black.opacity(0.12)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [
                Color.white.opacity(0.36),
                Color.white.opacity(0.12),
                Color.accentColor.opacity(0.04),
                Color.black.opacity(0.04)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var strokeGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.44 : 0.70),
                Color.white.opacity(colorScheme == .dark ? 0.14 : 0.28),
                Color.black.opacity(colorScheme == .dark ? 0.22 : 0.08)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

struct LiquidGlassButtonStyle: ButtonStyle {
    var circular = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(circular ? Font.body.weight(.semibold) : Font.subheadline.weight(.medium))
            .padding(.horizontal, circular ? 0 : 10)
            .frame(width: circular ? 34 : nil, height: 34)
            .foregroundStyle(Color.accentColor)
            .background {
                LiquidGlassBackground(
                    cornerRadius: 17,
                    material: .ultraThinMaterial,
                    shadowOpacity: 0.05,
                    shadowRadius: 5,
                    shadowY: 2
                )
            }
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
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                        selection = item
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: systemImage(item))
                            .font(.system(size: 20, weight: .semibold))
                        Text(title(item))
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(selection == item ? Color.accentColor : Color.primary.opacity(0.74))
                    .frame(width: 84)
                    .padding(.vertical, 7)
                    .background {
                        if selection == item {
                            LiquidGlassBackground(
                                cornerRadius: 27,
                                material: .thinMaterial,
                                shadowOpacity: colorScheme == .dark ? 0.14 : 0.06,
                                shadowRadius: 6,
                                shadowY: 2
                            )
                            .padding(-4)
                            .matchedGeometryEffect(id: "activeTab", in: activeTabNamespace)
                        }
                    }
                }
                .buttonStyle(LiquidGlassTabItemButtonStyle())
                .accessibilityLabel(title(item))
                .accessibilityAddTraits(selection == item ? [.isSelected] : [])
            }
        }
        .padding(5)
        .background {
            LiquidGlassBackground(
                cornerRadius: 33,
                material: .ultraThinMaterial,
                shadowOpacity: colorScheme == .dark ? 0.22 : 0.10,
                shadowRadius: 16,
                shadowY: 6
            )
        }
    }
}

extension View {
    @ViewBuilder
    func liquidGlassNavigationBar() -> some View {
        if LiquidGlassRuntime.usesCustomLiquidGlass {
            toolbarBackground(.ultraThinMaterial, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        } else {
            self
        }
    }

    @ViewBuilder
    func liquidGlassToolbarButton(circular: Bool = false) -> some View {
        if LiquidGlassRuntime.usesCustomLiquidGlass {
            buttonStyle(LiquidGlassButtonStyle(circular: circular))
        } else {
            self
        }
    }
}

enum LiquidGlassAppearance {
    static func configure() {
        guard LiquidGlassRuntime.usesCustomLiquidGlass else { return }

        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        appearance.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.12)
        appearance.shadowColor = UIColor.clear
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        appearance.largeTitleTextAttributes = [.foregroundColor: UIColor.label]

        let navigationBar = UINavigationBar.appearance()
        navigationBar.standardAppearance = appearance
        navigationBar.compactAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
    }
}
