import ImageIO
import AppKit
import LauncherTheme
import NXCore
import NXModel
import SwiftUI

/// Settings > Appearance: the launcher's colors and background, and the iPhone app's name and icon. Colors show at once in the
/// launcher and are where the iPhone app starts.
package struct AppearanceCard: View {
    @ObservedObject var theme: ThemeStore
    @ObservedObject var build: BuildStore
    @EnvironmentObject var loc: Localizer
    @State private var name: String
    @State private var pictureProblem: String?
    @FocusState private var naming: Bool

    package init(theme: ThemeStore, build: BuildStore) {
        self.theme = theme
        self.build = build
        _name = State(initialValue: theme.name == .standard ? "" : theme.name.text)
    }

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
            CardRow(loc.t("appearance.background"), message: ownColors) {
                LauncherSegmented(options: ThemeBackground.allCases.map { ($0.rawValue, loc.t("appearance.background." + $0.rawValue)) },
                                  selection: theme.background.rawValue) { raw in
                    if let background = ThemeBackground(rawValue: raw) { theme.choose(background) }
                }
                .compactFrame(minWidth: LauncherControl.width)
                .accessibilityElement(children: .contain).accessibilityLabel(loc.t("appearance.background"))
                .padTarget("appearance.background", scope: "main", activate: { moveBackground(1) }, adjust: { moveBackground($0) })
            }
        }
        CardGroup(loc.t("appearance.app")) {
            CardRow(loc.t("appearance.name"), message: nameMessage) { nameField }
            CardDivider()
            VStack(alignment: .leading, spacing: DS.Space.s) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: DS.Space.xs)], spacing: DS.Space.m) {
                    ForEach(BuiltInIcon.all) { icon in
                        tile(icon.title(in: loc.lang.code), id: icon.name, selected: theme.icon == icon.icon) {
                            if let preview = icon.preview { Image(decorative: preview, scale: 1).resizable() }
                        } action: { theme.choose(icon.icon) }
                    }
                    if let file = theme.pictureFile, let data = FileManager.default.contents(atPath: file.path) {
                        let icon = ThemePicture.icon(data)
                        tile(loc.t("appearance.picture"), id: "picture", selected: theme.icon == icon) { ThemePictureThumbnail(file: file) }
                            action: { theme.choose(icon) }
                    }
                    tile(loc.t("appearance.choosePicture"), id: "choose", selected: false) {
                        RoundedRectangle(cornerRadius: 13).strokeBorder(DS.Color.separator, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .overlay { Image(systemName: "photo.badge.plus").font(.system(size: 20)).foregroundStyle(DS.Color.textSecondary) }
                    } action: { pickPicture() }
                }
                if let iconMessage { DSRowMessageView(iconMessage) }
            }
            .padding(DS.Space.m)
            CardDivider()
            CardRow(loc.t("appearance.apply"), message: applyMessage) {
                if theme.applying == .running { ProgressView().controlSize(.small) }
                Button(loc.t("appearance.apply.action")) { build.applyLook() }.buttonStyle(LauncherSecondaryButtonStyle())
                    .disabled(build.running)
                    .padTarget("appearance.apply", scope: "main", enabled: !build.running) { build.applyLook() }
            }
        }
    }

    // MARK: The iPhone app

    private var nameField: some View {
        TextField(AppName.standard.text, text: $name)
            .textFieldStyle(.plain).font(DS.Font.body).foregroundStyle(DS.Color.textPrimary)
            .padding(.horizontal, DS.Space.s).frame(width: LauncherControl.width, height: DS.Control.height)
            .background(DS.Color.surfaceRaised, in: RoundedRectangle(cornerRadius: DS.Radius.chip))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.chip).strokeBorder(naming ? DS.Color.accent : DS.Color.separator))
            .focused($naming)
            .onChange(of: name) { typed in if let name = Self.name(typed) { theme.choose(name) } }
            .accessibilityLabel(loc.t("appearance.name"))
            .padTarget("appearance.name", scope: "main", radius: DS.Radius.chip) { naming = true }
    }

    /// An empty field is the standard name. nil: a name that cannot be used, which is not saved.
    private static func name(_ typed: String) -> AppName? {
        typed.allSatisfy(\.isWhitespace) ? .standard : AppName(typed)
    }

    private var nameMessage: DSRowMessage? {
        if Self.name(name) == nil { return .warning(loc.t("appearance.nameInvalid")) }
        return theme.onDevice.name.map { .info(String(format: loc.t("appearance.ownName"), $0.text)) }
    }

    private var iconMessage: DSRowMessage? {
        if let pictureProblem { return .error(pictureProblem) }
        return theme.onDevice.icon == nil ? nil : .info(loc.t("appearance.ownIcon"))
    }

    private var ownColors: DSRowMessage? {
        theme.onDevice.accent == nil && theme.onDevice.background == nil ? nil : .info(loc.t("appearance.ownColors"))
    }

    private var applyMessage: DSRowMessage {
        switch theme.applying {
        case .idle: .info(loc.t("appearance.apply.note"))
        case .running: .info(loc.t("appearance.apply.running"))
        case .done(let text): .info(text)
        case .failed(let text): .error(text)
        }
    }

    private func pickPicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pictureProblem = nil
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return pictureProblem = loc.t("artwork.error.unreadable") }
        do { try theme.usePicture(data) }
        catch is ThemePicture.Unreadable { pictureProblem = loc.t("artwork.error.notImage") }
        catch { pictureProblem = error.localizedDescription }
    }

    // MARK: Colors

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

    private func tile(_ name: String, id: String, selected: Bool, @ViewBuilder picture: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: DS.Space.xs) {
                picture()
                .frame(width: 56, height: 56)
                .overlay {
                    if selected { RoundedRectangle(cornerRadius: 17).inset(by: -4).strokeBorder(.white, lineWidth: 2) }
                }
                Text(name).font(selected ? DS.Font.callout.weight(.semibold) : DS.Font.callout)
                    .foregroundStyle(selected ? DS.Color.textPrimary : DS.Color.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(DS.Space.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .padTarget("appearance.icon." + id, scope: "main", radius: 12, activate: action)
    }
}

/// The player's picture in the shape iOS gives it. A view of its own, so it is read once and not with every color change.
private struct ThemePictureThumbnail: View {
    let file: URL

    var body: some View {
        if let source = CGImageSourceCreateWithURL(file as CFURL, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                       kCGImageSourceThumbnailMaxPixelSize: 112] as CFDictionary) {
            Image(decorative: image, scale: 2).resizable().clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }
}

extension BuiltInIcon {
    /// The iPhone app's own picture of it. The launcher carries that app's source, and a source checkout has it next to the launcher.
    var preview: CGImage? {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized.path
        guard let package = ShellInstall.shellPackage(resources: Bundle.main.resourceURL?.path, repo: checkout),
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: package + "/Sources/ShellUI/Resources/Icons/\(previewName).png") as CFURL, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
