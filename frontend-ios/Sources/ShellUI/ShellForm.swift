import SwiftUI

/// A settings page's form, its cards in the theme's color. A row that sets its own background keeps it.
struct ShellForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { Group { content }.listRowBackground(ShellPalette.card) }
    }
}
