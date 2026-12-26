import SwiftUI

/// The manual: chapters, a search box and the frequent questions.
struct ManualView: View {
    @State private var query = ""
    private let manual = Manual.shared

    var body: some View {
        HUDList {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                contents
            } else {
                results
            }
        }
        .searchable(text: $query, prompt: String(localized: "Buscar en el manual"))
        .navigationTitle("Manual")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Manual.Chapter.self) { ManualChapterView(chapter: $0) }
    }

    @ViewBuilder
    private var contents: some View {
        Section {
            ForEach(manual.chapters) { chapter in
                NavigationLink(value: chapter) {
                    HStack(spacing: 14) {
                        Image(systemName: chapter.icon)
                            .font(.system(size: 20))
                            .foregroundStyle(Neon.cyan)
                            .frame(width: 34)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(chapter.title).font(.headline)
                            Text(chapter.summary).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        } header: {
            HUDHeader("Paso a paso")
        }

        Section {
            ForEach(manual.faq, id: \.self) { ManualQuestionRow(question: $0) }
        } header: {
            HUDHeader("Preguntas frecuentes")
        }
    }

    @ViewBuilder
    private var results: some View {
        let found = manual.search(query)
        if found.topics.isEmpty, found.questions.isEmpty {
            Text("No hay nada con esas palabras.").foregroundStyle(.secondary)
        }
        ForEach(Array(found.topics.enumerated()), id: \.offset) { _, match in
            Section {
                ManualTopicView(topic: match.topic)
            } header: {
                Text(match.chapter.title)
            }
        }
        if !found.questions.isEmpty {
            Section {
                ForEach(found.questions, id: \.self) { ManualQuestionRow(question: $0) }
            } header: {
                HUDHeader("Preguntas frecuentes")
            }
        }
    }
}

/// One chapter: its topics, each with numbered steps.
struct ManualChapterView: View {
    let chapter: Manual.Chapter

    var body: some View {
        HUDList {
            Section {
                Text(chapter.summary).foregroundStyle(.secondary)
            }
            ForEach(chapter.topics, id: \.self) { topic in
                Section {
                    ManualTopicView(topic: topic)
                }
            }
        }
        .navigationTitle(chapter.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A topic: what it is for, the steps in order, an example and what to
/// watch out for.
struct ManualTopicView: View {
    let topic: Manual.Topic

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(topic.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(Neon.ice)
                .accessibilityAddTraits(.isHeader)
            if let intro = topic.intro {
                Text(intro).foregroundStyle(.secondary)
            }
            ForEach(Array(topic.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.system(size: 14, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.black)
                        .frame(width: 24, height: 24)
                        .background(Neon.cyan, in: Chamfer(cut: 6))
                        .accessibilityHidden(true)
                    Text(step)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: "\(index + 1). \(step)"))
            }
            if let example = topic.example {
                note("Ejemplo", example, icon: "lightbulb.fill", tint: Neon.lime)
            }
            ForEach(topic.tips ?? [], id: \.self) { tip in
                note("Consejo", tip, icon: "hand.thumbsup.fill", tint: Neon.violet)
            }
            if let warning = topic.warning {
                note("Ojo", warning, icon: "exclamationmark.triangle.fill", tint: Neon.amber)
            }
        }
        .padding(.vertical, 6)
    }

    private func note(_ title: LocalizedStringKey, _ text: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.bold))
                .textCase(.uppercase)
                .foregroundStyle(tint)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.1), in: Chamfer(cut: 8))
        .overlay(Chamfer(cut: 8).strokeBorder(tint.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// A frequent question that opens to show its answer.
struct ManualQuestionRow: View {
    let question: Manual.Question
    @State private var isOpen = false

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            Text(question.a)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
        } label: {
            Text(question.q).font(.body.weight(.semibold))
        }
    }
}
