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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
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
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            nativeTabBar
        } else {
            fallbackTabBar
        }
        #else
        fallbackTabBar
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private var nativeTabBar: some View {
        NativeLiquidGlassTabControl(
            itemCount: items.count,
            titles: items.map(title),
            systemImages: items.map(systemImage),
            selectedIndex: selectedIndex,
            onSelect: select
        )
        .frame(maxWidth: .infinity)
        .frame(height: 56)
    }
    #endif

    private var fallbackTabBar: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                Button {
                    select(item)
                } label: {
                    tabLabel(item)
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

    private func tabLabel(_ item: Item) -> some View {
        VStack(spacing: 2) {
            Image(systemName: systemImage(item))
                .font(.system(size: 20, weight: .semibold))
            Text(title(item))
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(isVisuallySelected(item) ? Color.accentColor : Color.primary)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var selectedIndex: Int {
        items.firstIndex(of: selection) ?? 0
    }

    private func isVisuallySelected(_ item: Item) -> Bool {
        selection == item
    }

    private func select(index: Int) {
        guard items.indices.contains(index) else { return }
        select(items[index])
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

private struct NativeLiquidGlassTabControl: UIViewRepresentable {
    var itemCount: Int
    var titles: [String]
    var systemImages: [String]
    var selectedIndex: Int
    var onSelect: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect, selectedIndex: selectedIndex)
    }

    func makeUIView(context: Context) -> LiquidGlassSegmentedControl {
        let control = LiquidGlassSegmentedControl(items: Array(repeating: "", count: itemCount))
        control.selectedSegmentIndex = selectedIndex
        control.selectedSegmentTintColor = nil
        control.backgroundColor = .clear
        control.apportionsSegmentWidthsByContent = false
        control.accessibilityElementsHidden = false
        let dividerStates: [UIControl.State] = [
            .normal,
            .selected,
            .highlighted,
            [.selected, .highlighted]
        ]
        for leftState in dividerStates {
            for rightState in dividerStates {
                control.setDividerImage(
                    LiquidGlassSegmentedControl.transparentImage,
                    forLeftSegmentState: leftState,
                    rightSegmentState: rightState,
                    barMetrics: .default
                )
            }
        }
        control.configureSegmentContent(titles: titles, systemImages: systemImages)
        control.addAction(
            UIAction { [weak control, weak coordinator = context.coordinator] _ in
                guard let control, let coordinator else { return }
                control.refreshSegmentImages()
                coordinator.selectionChanged(in: control)
            },
            for: .valueChanged
        )
        control.onTouchBegan = { [weak coordinator = context.coordinator] in
            coordinator?.touchBegan()
        }
        control.onTouchEnded = { [weak control, weak coordinator = context.coordinator] cancelled in
            guard let control else { return }
            coordinator?.touchEnded(in: control, cancelled: cancelled)
        }
        return control
    }

    func updateUIView(_ control: LiquidGlassSegmentedControl, context: Context) {
        context.coordinator.onSelect = onSelect
        control.configureSegmentContent(titles: titles, systemImages: systemImages)
        guard !context.coordinator.isUserInteracting else { return }
        context.coordinator.committedIndex = selectedIndex
        if control.selectedSegmentIndex != selectedIndex {
            control.selectedSegmentIndex = selectedIndex
        }
        control.refreshSegmentImages()
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: LiquidGlassSegmentedControl,
        context: Context
    ) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    final class Coordinator {
        var onSelect: (Int) -> Void
        var committedIndex: Int
        var pendingIndex: Int?
        private var isTouching = false

        var isUserInteracting: Bool {
            isTouching || pendingIndex != nil
        }

        init(onSelect: @escaping (Int) -> Void, selectedIndex: Int) {
            self.onSelect = onSelect
            committedIndex = selectedIndex
        }

        func touchBegan() {
            isTouching = true
        }

        func selectionChanged(in control: UISegmentedControl) {
            let index = control.selectedSegmentIndex
            if isTouching {
                pendingIndex = index
            } else {
                commit(index)
            }
        }

        func touchEnded(in control: UISegmentedControl, cancelled: Bool) {
            isTouching = false
            if cancelled {
                pendingIndex = nil
                control.selectedSegmentIndex = committedIndex
            } else if let pendingIndex {
                commit(pendingIndex)
            }
            if let control = control as? LiquidGlassSegmentedControl {
                control.refreshSegmentImages()
            }
        }

        private func commit(_ index: Int) {
            pendingIndex = nil
            committedIndex = index
            onSelect(index)
        }
    }
}

private final class LiquidGlassSegmentedControl: UISegmentedControl {
    var onTouchBegan: (() -> Void)?
    var onTouchEnded: ((_ cancelled: Bool) -> Void)?

    static let transparentImage: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
    }()

    private var activeTouches: Set<UITouch>?
    private var activeEvent: UIEvent?
    private var downX: CGFloat = 0
    private var isDraggingLens = false
    private var grabWorkItem: DispatchWorkItem?
    private var xOffset: CGFloat = 0
    private var lastTranslatedX: CGFloat = 0
    private var conversionOverride: (now: CGPoint, previous: CGPoint, x: CGFloat)?
    private var segmentTitles: [String] = []
    private var segmentSystemImages: [String] = []

    override var alignmentRectInsets: UIEdgeInsets { .zero }

    func configureSegmentContent(titles: [String], systemImages: [String]) {
        guard titles != segmentTitles || systemImages != segmentSystemImages else { return }
        segmentTitles = titles
        segmentSystemImages = systemImages
        refreshSegmentImages()
    }

    func refreshSegmentImages() {
        guard segmentTitles.count == numberOfSegments,
              segmentSystemImages.count == numberOfSegments
        else { return }
        for index in 0..<numberOfSegments {
            let image = Self.segmentImage(
                title: segmentTitles[index],
                systemImage: segmentSystemImages[index],
                selected: index == selectedSegmentIndex,
                traitCollection: traitCollection
            )
            setImage(image, forSegmentAt: index)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refreshSegmentImages()
    }

    private static func segmentImage(
        title: String,
        systemImage: String,
        selected: Bool,
        traitCollection: UITraitCollection
    ) -> UIImage {
        let color: UIColor = selected ? .systemBlue : .label
        let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        let symbol = UIImage(systemName: systemImage, withConfiguration: symbolConfiguration)?
            .withTintColor(color, renderingMode: .alwaysOriginal)
        let font = UIFont.systemFont(ofSize: 11, weight: .medium)
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let textSize = title.size(withAttributes: textAttributes)
        let iconSize = symbol?.size ?? .zero
        let spacing: CGFloat = symbol == nil ? 0 : 2
        let size = CGSize(
            width: max(iconSize.width, textSize.width).rounded(.up),
            height: (iconSize.height + spacing + textSize.height).rounded(.up)
        )
        let format = UIGraphicsImageRendererFormat(for: traitCollection)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            if let symbol {
                symbol.draw(at: CGPoint(x: (size.width - iconSize.width) / 2, y: 0))
            }
            title.draw(
                at: CGPoint(
                    x: (size.width - textSize.width) / 2,
                    y: iconSize.height + spacing
                ),
                withAttributes: textAttributes
            )
        }
        let renderedImage = image.withRenderingMode(.alwaysOriginal)
        renderedImage.accessibilityLabel = title
        return renderedImage
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchBegan?()
        cancelGrab()
        activeTouches = touches
        activeEvent = event
        let x = touches.first?.location(in: self).x ?? 0
        downX = x
        isDraggingLens = tab(at: x) == selectedSegmentIndex
        xOffset = 0
        lastTranslatedX = x
        forward(touches, event: event) {
            super.touchesBegan(touches, with: event)
        }
        scheduleGrabIfNeeded()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouches != nil else {
            super.touchesMoved(touches, with: event)
            return
        }
        if !isDraggingLens, let x = touches.first?.location(in: self).x, abs(x - downX) > 10 {
            grab(tab(at: x), underFinger: true)
        }
        forward(touches, event: event) {
            super.touchesMoved(touches, with: event)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelGrab()
        forward(touches, event: event) {
            super.touchesEnded(touches, with: event)
        }
        resetTouchState()
        onTouchEnded?(false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelGrab()
        super.touchesCancelled(touches, with: event)
        resetTouchState()
        onTouchEnded?(true)
    }

    override func convert(_ point: CGPoint, from view: UIView?) -> CGPoint {
        var converted = super.convert(point, from: view)
        if let conversionOverride, view === window {
            if point == conversionOverride.now {
                converted.x = conversionOverride.x
            } else if point == conversionOverride.previous {
                converted.x = lastTranslatedX
            }
        }
        return converted
    }

    private func scheduleGrabIfNeeded() {
        guard !isDraggingLens else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self,
                  activeTouches != nil,
                  !isDraggingLens,
                  let x = activeTouches?.first?.location(in: self).x
            else { return }
            let index = tab(at: x)
            guard index != selectedSegmentIndex else { return }
            grab(index)
        }
        grabWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: workItem)
    }

    private func grab(_ index: Int, underFinger: Bool = false) {
        guard let touches = activeTouches, let event = activeEvent else { return }
        cancelGrab()
        isDraggingLens = true
        super.touchesCancelled(touches, with: event)
        selectedSegmentIndex = index
        sendActions(for: .valueChanged)
        forward(touches, event: event) {
            super.touchesBegan(touches, with: event)
        }
        if underFinger {
            xOffset = lastTranslatedX - centerX(of: index)
        }
    }

    private func forward(_ touches: Set<UITouch>, event: UIEvent?, _ call: () -> Void) {
        guard let touch = touches.first, let window else {
            call()
            return
        }
        let now = touch.location(in: window)
        let x = super.convert(now, from: window).x + xOffset
        conversionOverride = (now, touch.previousLocation(in: window), x)
        call()
        conversionOverride = nil
        lastTranslatedX = x
    }

    private func tab(at x: CGFloat) -> Int {
        guard numberOfSegments > 0, bounds.width > 0 else { return 0 }
        let width = bounds.width / CGFloat(numberOfSegments)
        return min(max(Int(x / width), 0), numberOfSegments - 1)
    }

    private func centerX(of index: Int) -> CGFloat {
        guard numberOfSegments > 0 else { return 0 }
        let width = bounds.width / CGFloat(numberOfSegments)
        return (CGFloat(index) + 0.5) * width
    }

    private func cancelGrab() {
        grabWorkItem?.cancel()
        grabWorkItem = nil
    }

    private func resetTouchState() {
        activeTouches = nil
        activeEvent = nil
        isDraggingLens = false
        xOffset = 0
        lastTranslatedX = 0
        conversionOverride = nil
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
