import SwiftUI

/// A toolbar button's symbol. On a filled button iOS picks black or white itself and ignores `foregroundStyle`, and its white
/// is hard to read on a light accent, so with an `ink` the image carries its own color.
struct ToolbarSymbol: View {
    let name: String
    let ink: Color?

    var body: some View {
        #if os(iOS)
        if let ink, let image = UIImage(systemName: name) {
            Image(uiImage: image.withTintColor(UIColor(ink), renderingMode: .alwaysOriginal))
        } else {
            Image(systemName: name)
        }
        #else
        if let ink { Image(systemName: name).foregroundStyle(ink) } else { Image(systemName: name) }
        #endif
    }
}
