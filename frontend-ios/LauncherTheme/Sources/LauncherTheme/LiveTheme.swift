import Combine
import Foundation
import Observation

/// The colors on screen now. A SwiftUI view that reads them while it draws is redrawn when they change, and keeps its state.
/// Reading is safe from any thread, because artwork is drawn off the main one. Set it on the main thread.
///
/// On macOS 14, iOS 17 and later the views observe it by reading it. macOS 13 has no such tracking: there a window observes
/// `objectWillChange` and rebuilds.
public final class LiveTheme: ObservableObject, @unchecked Sendable {
    public static let shared = LiveTheme()

    private let lock = NSLock()
    private var stored = ThemeColors.standard
    private let registrar: Any?

    private init() {
        if #available(macOS 14, iOS 17, *) { registrar = ObservationRegistrar() } else { registrar = nil }
    }

    public var colors: ThemeColors {
        get {
            if #available(macOS 14, iOS 17, *) { (registrar as? ObservationRegistrar)?.access(self, keyPath: \.colors) }
            return lock.withLock { stored }
        }
        set {
            dispatchPrecondition(condition: .onQueue(.main))
            guard newValue != lock.withLock({ stored }) else { return }
            objectWillChange.send()
            func store() { lock.withLock { stored = newValue } }
            if #available(macOS 14, iOS 17, *), let registrar = registrar as? ObservationRegistrar {
                registrar.withMutation(of: self, keyPath: \.colors) { store() }
            } else {
                store()
            }
        }
    }
}

@available(macOS 14, iOS 17, *)
extension LiveTheme: Observable {}
