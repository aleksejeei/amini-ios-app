import Foundation
import SwiftUI

struct BottomActionSheetModel: Identifiable {
    struct Action: Identifiable {
        enum Role: Equatable {
            case normal
            case destructive
        }

        let id = UUID()
        let title: String
        let role: Role
        let perform: () -> Void

        init(_ title: String, role: Role = .normal, perform: @escaping () -> Void) {
            self.title = title
            self.role = role
            self.perform = perform
        }
    }

    let id = UUID()
    let title: String
    let message: String?
    let actions: [Action]
    let cancelTitle: String

    init(
        title: String,
        message: String? = nil,
        actions: [Action],
        cancelTitle: String = "Отмена"
    ) {
        self.title = title
        self.message = message
        self.actions = actions
        self.cancelTitle = cancelTitle
    }
}

extension View {
    func bottomActionSheet(item: Binding<BottomActionSheetModel?>) -> some View {
        modifier(BottomActionSheetModifier(item: item))
    }
}

private struct BottomActionSheetModifier: ViewModifier {
    @Binding var item: BottomActionSheetModel?

    func body(content: Content) -> some View {
        ZStack {
            content
            if let sheet = item {
                Color.black.opacity(0.30)
                    .ignoresSafeArea()
                    .onTapGesture { item = nil }
                    .transition(.opacity)
                VStack {
                    Spacer(minLength: 0)
                    BottomActionSheetPanel(sheet: sheet) {
                        item = nil
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .zIndex(2)
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: item != nil)
    }
}

private struct BottomActionSheetPanel: View {
    let sheet: BottomActionSheetModel
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 7) {
                Text(sheet.title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                if let message = sheet.message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ForEach(sheet.actions) { action in
                Divider()
                Button {
                    dismiss()
                    action.perform()
                } label: {
                    Text(action.title)
                        .font(.body.weight(action.role == .destructive ? .semibold : .medium))
                        .foregroundStyle(action.role == .destructive ? Color.red : Color.accentColor)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Divider()
            Button {
                dismiss()
            } label: {
                Text(sheet.cancelTitle)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: 430)
        .background {
            LiquidGlassBackground(
                cornerRadius: 26,
                material: .regularMaterial,
                shadowOpacity: 0.24,
                shadowRadius: 18,
                shadowY: 8,
                darkOverlayOpacity: 0.10
            )
        }
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
