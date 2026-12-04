import AppKit

/// Copia texto sensible al portapapeles sin dejarlo expuesto:
/// - Lo marca como oculto y transitorio (convención de nspasteboard.org), así los gestores de portapapeles
///   (Raycast, Paste, Maccy, Alfred…) no lo guardan en su historial.
/// - Lo borra a los 60 segundos si sigue siendo lo último copiado.
nonisolated enum SecureClipboard {
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    @MainActor
    static func copy(_ text: String, clearAfter seconds: Double = 60) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: concealed)
        pasteboard.setString("", forType: transient)
        let changeCount = pasteboard.changeCount

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            // Si el usuario copió otra cosa mientras tanto, no se toca.
            if pasteboard.changeCount == changeCount {
                pasteboard.clearContents()
            }
        }
    }
}
