import ImageIO
import LauncherTheme
import SwiftUI

/// Settings > Appearance: this app's colors, background and icon. An option follows the Mac until it is chosen here, each on its own.
struct AppearanceView: View {
    let theme: ShellTheme
    let onChange: (ThemeOptions) -> Void
    var onUseNewIcon: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.shellFocus) private var focus
    @ScaledMetric(relativeTo: .caption) private var swatchWidth = 84

    private var accent: ThemeAccent { theme.resolved.accent }
    private var background: ThemeBackground { theme.resolved.background }

    var body: some View {
        ScrollViewReader { proxy in
            ShellForm {
                colors
                backgrounds
                icons
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(ShellPalette.background)
            .onChange(of: focus.id) { _, id in
                guard let id, id.hasPrefix("apr.") else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .tint(ShellPalette.cream)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("appearance.view")
    }

    private var colors: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: swatchWidth), spacing: 14)], spacing: 16) {
                ForEach(ThemePalette.allCases, id: \.self) { palette in swatch(palette) }
            }
            .padding(.vertical, 8)
            ColorPicker(selection: Binding(get: { accent.color.cgColor() }, set: { picked in
                if let choice = ThemeAccent.choice(picked, over: accent) { choose { $0.accent = choice } }
            }), supportsOpacity: false) {
                HStack {
                    Label(ShellStrings.text("Custom color"), systemImage: "eyedropper").labelStyle(SettingsRowLabelStyle())
                    if case .custom = accent { Spacer(); checkmark }
                }
            }
            .accessibilityIdentifier("appearance.color.custom")
            if theme.device.accent != nil { useMac("color") { $0.accent = nil } }
        } header: {
            Text(ShellStrings.text("Colors"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let status = theme.resolved.colors.resembles {
                    Label(Self.note(status), systemImage: "exclamationmark.circle").labelStyle(.titleAndIcon)
                        .accessibilityIdentifier("appearance.color.note")
                }
                source(ownChoice: theme.device.accent != nil)
            }
        }
    }

    private var backgrounds: some View {
        Section {
            ForEach(ThemeBackground.allCases, id: \.self) { option in
                let pick = { choose { $0.background = option } }
                Button(action: pick) {
                    HStack(spacing: 12) {
                        sample(ThemeColors(accent: accent, background: option))
                        Text(Self.name(option)).foregroundStyle(.primary)
                        Spacer()
                        if background == option { checkmark }
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(background == option ? .isSelected : [])
                .accessibilityIdentifier("appearance.background.\(option.rawValue)")
                .shellTarget("apr.background.\(option.rawValue)", action: pick)
            }
            if theme.device.background != nil { useMac("background") { $0.background = nil } }
        } header: {
            Text(ShellStrings.text("Background"))
        } footer: {
            source(ownChoice: theme.device.background != nil)
        }
    }

    private var icons: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: swatchWidth), spacing: 14)], spacing: 16) {
                ForEach(BuiltInIcon.all) { icon in tile(icon) }
            }
            .padding(.vertical, 8)
            if let new = theme.newIcon {
                Button(action: onUseNewIcon) {
                    HStack(spacing: 12) {
                        picture(new, size: 32)
                        Text(ShellStrings.text("Use the new icon"))
                        Spacer()
                        Text(Self.name(new)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("appearance.icon.new")
                .shellTarget("apr.icon.new", action: onUseNewIcon)
            }
            if theme.device.icon != nil { useMac("icon") { $0.icon = nil } }
        } header: {
            Text(ShellStrings.text("App icon"))
        } footer: {
            source(ownChoice: theme.device.icon != nil)
        }
    }

    /// The check is on the icon that is on the Home Screen now.
    private func tile(_ icon: BuiltInIcon) -> some View {
        let selected = theme.shownIcon == icon.icon
        let pick = { choose { $0.icon = icon.icon } }
        return Button(action: pick) {
            VStack(spacing: 8) {
                picture(icon, size: 64)
                    .overlay {
                        if selected { RoundedRectangle(cornerRadius: 19).inset(by: -4).strokeBorder(.white, lineWidth: 2) }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill").font(.body.weight(.bold)).foregroundStyle(.black, .white).offset(x: 6, y: 6)
                        }
                    }
                Text(Self.name(icon)).shellText(13, selected ? .semibold : .regular, relativeTo: .footnote)
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.name(icon))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("appearance.icon.\(icon.name)")
        .shellTarget("apr.icon.\(icon.name)", action: pick)
    }

    @ViewBuilder private func picture(_ icon: BuiltInIcon, size: CGFloat) -> some View {
        if let preview = icon.preview {
            Image(decorative: preview, scale: 1).resizable().frame(width: size, height: size)
        }
    }

    private func swatch(_ palette: ThemePalette) -> some View {
        let selected = accent == .palette(palette), shape = RoundedRectangle(cornerRadius: 12)
        let pick = { choose { $0.accent = .palette(palette) } }
        return Button(action: pick) {
            VStack(spacing: 8) {
                HStack(spacing: 0) { palette.accent.color; palette.highlight.color }
                    .frame(height: 44)
                    .clipShape(shape)
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(.black)
                            shape.inset(by: -4).strokeBorder(.white, lineWidth: 2)
                        }
                    }
                Text(Self.name(palette)).shellText(13, selected ? .semibold : .regular, relativeTo: .footnote)
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)   // in a form, a button of any other style takes taps for its whole row
        .accessibilityLabel(Self.name(palette))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("appearance.color.\(palette.rawValue)")
        .shellTarget("apr.color.\(palette.rawValue)", action: pick)
    }

    /// The page color with a card on it, as the screens use them.
    private func sample(_ colors: ThemeColors) -> some View {
        RoundedRectangle(cornerRadius: 7).fill(colors.page.color)
            .overlay { RoundedRectangle(cornerRadius: 3).fill(colors.surfaceRaised.color).padding(7) }
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.25)) }
            .frame(width: 44, height: 30)
            .accessibilityHidden(true)
    }

    private var checkmark: some View {
        Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(ShellPalette.cream).accessibilityHidden(true)
    }

    private func useMac(_ option: String, _ clear: @escaping (inout ThemeOptions) -> Void) -> some View {
        let act = { choose(clear) }
        return Button(ShellStrings.text("Use the Mac’s setting"), action: act)
            .accessibilityIdentifier("appearance.\(option).useMac")
            .shellTarget("apr.\(option).useMac", action: act)
    }

    private func source(ownChoice: Bool) -> some View {
        Text(ownChoice ? ShellStrings.text("Chosen on this device. Your Mac does not change it.")
                       : ShellStrings.text("Follows NX2Apple on your Mac until you choose something here."))
    }

    private func choose(_ change: (inout ThemeOptions) -> Void) {
        var options = theme.device
        change(&options)
        onChange(options)
    }

    static func name(_ icon: BuiltInIcon) -> String { icon.title(in: ShellStrings.bundle.preferredLocalizations.first ?? "en") }

    static func name(_ palette: ThemePalette) -> String {
        switch palette {
        case .cream: ShellStrings.text("Cream")
        case .arcade: ShellStrings.text("Arcade")
        case .ocean: ShellStrings.text("Ocean")
        case .violet: ShellStrings.text("Violet")
        case .lagoon: ShellStrings.text("Lagoon")
        case .emerald: ShellStrings.text("Emerald")
        case .blush: ShellStrings.text("Blush")
        case .ice: ShellStrings.text("Ice")
        case .orchid: ShellStrings.text("Orchid")
        }
    }

    static func name(_ background: ThemeBackground) -> String {
        switch background {
        case .gray: ShellStrings.text("Dark gray")
        case .black: ShellStrings.text("Black")
        case .tinted: ShellStrings.text("Tinted")
        }
    }

    static func note(_ status: ThemeStatus) -> String {
        switch status {
        case .ready: ShellStrings.text("This color looks like the one for ready games.")
        case .warning: ShellStrings.text("This color looks like the one for warnings.")
        case .error: ShellStrings.text("This color looks like the one for errors.")
        }
    }
}

extension BuiltInIcon {
    /// As iOS draws it, rounded corners included (tools/app_icons.py).
    var preview: CGImage? {
        guard let file = Bundle.module.url(forResource: previewName, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
