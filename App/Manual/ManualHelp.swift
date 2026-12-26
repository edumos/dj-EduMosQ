import SwiftUI

/// The manual in a sheet of its own: the whole of it, or the chapter about
/// the screen the question was asked from.
struct ManualSheet: View {
    var chapterID: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let chapterID, let chapter = Manual.shared.chapter(chapterID) {
                    ManualChapterView(chapter: chapter)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                NavigationLink("Todo el manual") { ManualView() }
                            }
                        }
                } else {
                    ManualView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// A "?" in the navigation bar that opens the manual at the chapter about
/// this screen.
private struct ManualHelp: ViewModifier {
    let chapterID: String
    @State private var isShowing = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowing = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel("Ayuda de esta pantalla")
                }
            }
            .sheet(isPresented: $isShowing) {
                ManualSheet(chapterID: chapterID)
            }
    }
}

extension View {
    /// Adds the "?" that explains this screen, step by step.
    func manualHelp(_ chapterID: String) -> some View {
        modifier(ManualHelp(chapterID: chapterID))
    }
}
