import LauncherTheme
import NXModel
import SwiftUI

/// Settings > Appearance: the launcher's colors and background. A choice shows at once and is where the iPhone app starts.
package struct AppearanceCard: View {
    @ObservedObject var theme: ThemeStore
    @EnvironmentObject var loc: Localizer

    package init(theme: ThemeStore) { self.theme = theme }

    package var body: some View {
        CardGroup(loc.t("appearance.colors")) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: DS.Space.xs)], spacing: DS.Space.m) {
                ForEach(ThemePalette.allCases, id: \.self) { swatch($0) }
            }
            .padding(DS.Space.m)
            CardDivider()
            CardRow(loc.t("appearance.custom"), message: resembles) {
                if case .custom = theme.accent {
                    Image(systemName: "checkmark").font(DS.Font.body.weight(.semibold)).foregroundStyle(DS.Color.accentText)
                        .accessibilityHidden(true)
                }
                ColorPicker(loc.t("appearance.custom"), selection: Binding(get: { theme.accent.color.cgColor() }, set: { picked in
                    if let choice = ThemeAccent.choice(picked, over: theme.accent) { theme.choose(choice) }
                }), supportsOpacity: false)
                .labelsHidden()
            }
            CardDivider()
            CardRow(loc.t("appearance.background")) {
                LauncherSegmented(options: ThemeBackground.allCases.map { ($0.rawValue, loc.t("appearance.background." + $0.rawValue)) },
                                  selection: theme.background.rawValue) { raw in
                    if let background = ThemeBackground(rawValue: raw) { theme.choose(background) }
                }
                .compactFrame(minWidth: LauncherControl.width)
                .accessibilityElement(children: .contain).accessibilityLabel(loc.t("appearance.background"))
                .padTarget("appearance.background", scope: "main", activate: { moveBackground(1) }, adjust: { moveBackground($0) })
            }
        }
    }

    private var resembles: DSRowMessage? {
        switch ThemeColors(accent: theme.accent, background: theme.background).resembles {
        case .ready: .info(loc.t("appearance.likeReady"))
        case .warning: .info(loc.t("appearance.likeWarning"))
        case .error: .info(loc.t("appearance.likeError"))
        case nil: nil
        }
    }

    private func moveBackground(_ by: Int) {
        let all = ThemeBackground.allCases
        let at = all.firstIndex(of: theme.background) ?? 0
        theme.choose(all[(at + by + all.count) % all.count])
    }

    private func swatch(_ palette: ThemePalette) -> some View {
        let selected = theme.accent == .palette(palette), shape = RoundedRectangle(cornerRadius: 10)
        let name = loc.t("appearance.palette." + palette.rawValue)
        return Button { theme.choose(.palette(palette)) } label: {
            VStack(spacing: DS.Space.xs) {
                HStack(spacing: 0) { palette.accent.color; palette.highlight.color }
                    .frame(height: 38)
                    .clipShape(shape)
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.black).accessibilityHidden(true)
                            shape.inset(by: -4).strokeBorder(.white, lineWidth: 2)
                        }
                    }
                Text(name).font(selected ? DS.Font.callout.weight(.semibold) : DS.Font.callout)
                    .foregroundStyle(selected ? DS.Color.textPrimary : DS.Color.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(DS.Space.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .padTarget("appearance.palette." + palette.rawValue, scope: "main", radius: 12) { theme.choose(.palette(palette)) }
    }
}
