import NXModel
import SwiftUI

/// The iPhone's own name or icon could not be read before an install (`ThemeStore.question`). They are never replaced without this.
package struct LookQuestionSheet: View {
    let question: ThemeStore.Question
    let stop: () -> Void
    let answer: (_ useMac: Bool) -> Void
    @EnvironmentObject private var loc: Localizer
    @EnvironmentObject private var pad: PadFocus

    package init(question: ThemeStore.Question, stop: @escaping () -> Void, answer: @escaping (_ useMac: Bool) -> Void) {
        self.question = question; self.stop = stop; self.answer = answer
    }

    package var body: some View {
        DSSheet(title: loc.t("appearance.ask.title"), message: String(format: loc.t("appearance.ask.note"), question.device)) {
            Text(question.why).font(DS.Font.callout).foregroundStyle(DS.Color.textSecondary).fixedSize(horizontal: false, vertical: true)
        } leading: {
            Button(loc.t("appearance.ask.cancel"), action: stop)
                .buttonStyle(DSSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .padTarget("lookQuestion.stop", scope: "lookQuestion", activate: stop)
        } buttons: {
            Button(loc.t("appearance.ask.useMac")) { answer(true) }
                .buttonStyle(DSSecondaryButtonStyle())
                .padTarget("lookQuestion.useMac", scope: "lookQuestion") { answer(true) }
            DSSheetPrimaryButton(loc.t("appearance.ask.tryAgain")) { answer(false) }
                .padTarget("lookQuestion.tryAgain", scope: "lookQuestion", focusColor: DS.Color.accentOn) { answer(false) }
        }
        .padScope("lookQuestion", pad)
        .onAppear { pad.focused = "lookQuestion.tryAgain" }
    }
}

private struct LookQuestion: ViewModifier {
    @ObservedObject var theme: ThemeStore
    let build: BuildStore
    let scope: () -> String
    @EnvironmentObject private var pad: PadFocus
    @EnvironmentObject private var loc: Localizer

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { theme.question != nil }, set: { if !$0, theme.question != nil { build.stop() } }),
                      onDismiss: { pad.scope = scope() }) {
            if let question = theme.question {
                LookQuestionSheet(question: question, stop: { build.stop() }, answer: { theme.answer($0 ? .useMac : .tryAgain) })
                    .environmentObject(loc).environmentObject(pad)
            }
        }
    }
}

package extension View {
    /// Shows the question over whichever page is open.
    func lookQuestion(_ theme: ThemeStore, build: BuildStore, scope: @escaping () -> String) -> some View {
        modifier(LookQuestion(theme: theme, build: build, scope: scope))
    }
}
