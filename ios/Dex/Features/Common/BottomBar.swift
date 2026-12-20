import NucleusUI
import SwiftUI

/// The floating glass bar on the root screens, with the scanner raised in the middle.
struct BottomBar: View {
    @Environment(Navigator.self) private var navigator
    @Namespace private var pill

    var body: some View {
        NucleusGlassContainer(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    item(.dex, "rectangle.stack.fill", "Dex")
                    item(.collection, "square.grid.2x2.fill", "Collection")
                }
                .padding(4)
                .nucleusGlass(in: Capsule())

                Button {
                    Haptics.tap()
                    navigator.scanning = true
                } label: {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 62, height: 62)
                        .background(Circle().fill(Nucleus.primaryGradient))
                        .shadow(color: Nucleus.accent.opacity(0.45), radius: 12, y: 6)
                }
                .buttonStyle(NucleusPressStyle())
                .accessibilityLabel("Scan cards")

                HStack(spacing: 0) {
                    item(.binders, "book.closed.fill", "Binders")
                    item(.stats, "chart.bar.xaxis", "Stats")
                }
                .padding(4)
                .nucleusGlass(in: Capsule())
            }
        }
        .padding(.horizontal, 12)
    }

    private func item(_ tab: Tab, _ icon: String, _ title: LocalizedStringKey) -> some View {
        let active = navigator.tab == tab
        return Button {
            guard !active else { return }
            Haptics.selection()
            withAnimation(NucleusMotion.quick) { navigator.tab = tab }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(active ? Nucleus.accent : Nucleus.secondaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background {
                if active {
                    Capsule().fill(Nucleus.well).matchedGeometryEffect(id: "pill", in: pill)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
