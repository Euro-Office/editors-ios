// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#if os(iOS)
import EditorsEngine
import SwiftUI

/// The current slide's settings, read from the engine for the slide tab
private struct SlideSettings {
    var slide: SlideInfo?
    var layouts: [SlideLayout] = []
    var background: String?
    var wide = true
}

/// The format inspector's slide tab, as Keynote's: layout, the design of all slides, background,
/// transition, how the slideshow goes on, skipping, the slides' size and the presenter notes.
struct SlidePanel: View {
    let model: InspectorModel
    @State private var settings = SlideSettings()

    /// Asc.c_oAscSlideTransitionTypes with the option they start with
    private static let transitions: [(type: Int, option: Int, title: String)] = [
        (0, 0, String(localized: "None")), (1, 0, String(localized: "Fade")), (2, 4, String(localized: "Push")),
        (3, 4, String(localized: "Wipe")), (4, 10, String(localized: "Split")), (5, 4, String(localized: "Uncover")),
        (6, 4, String(localized: "Cover")), (7, 14, String(localized: "Clock")), (8, 17, String(localized: "Zoom"))
    ]
    /// Asc.c_oAscSlideTransitionParams: where the new slide comes from
    private static let directions: [(Int, String)] = [
        (2, String(localized: "From Left")), (3, String(localized: "From Top")),
        (4, String(localized: "From Right")), (5, String(localized: "From Bottom"))
    ]

    var body: some View {
        let slide = settings.slide
        let transition = slide?.transition
        Group {
            Section {
                NavigationLink {
                    NameList(title: String(localized: "Layout"), names: settings.layouts.map(\.name), selected: slide?.layout ?? "") { name in
                        guard let layout = settings.layouts.first(where: { $0.name == name }) else { return }
                        model.run { try $0.setLayout(layout.index) }
                    }
                } label: {
                    LabeledContent(String(localized: "Layout"), value: slide?.layout ?? "")
                }
                .accessibilityIdentifier("inspector.slide.layout")
                NavigationLink(String(localized: "Theme")) {
                    PreviewGrid(model: model, kind: "themes", title: String(localized: "Theme"), width: 140) { id in
                        guard let index = Int(id) else { return }
                        model.run { try $0.setTheme(index) }
                    }
                }
                .accessibilityIdentifier("inspector.slide.theme")
                Toggle(String(localized: "Skip Slide"), isOn: Binding(get: { slide?.hidden ?? false }, set: { hide in
                    model.run { try $0.hideSlide(hide) }
                }))
                .accessibilityIdentifier("inspector.slide.skip")
            }
            Section(String(localized: "Background")) {
                Swatches(colors: model.colors, selected: settings.background ?? "", none: String(localized: "None"),
                         id: "inspector.slide.background") { color in
                    model.run { try $0.setSlideBackground(color ?? "") }
                }
            }
            Section(String(localized: "Transition")) {
                Picker(String(localized: "Effect"), selection: Binding(get: { transition?.type ?? 0 }, set: { type in
                    let option = Self.transitions.first { $0.type == type }?.option ?? 0
                    setTransition(type: type, option: option)
                })) {
                    ForEach(Self.transitions, id: \.type) { Text($0.title).tag($0.type) }
                }
                .accessibilityIdentifier("inspector.slide.transition")
                if let transition, [2, 3, 5, 6].contains(transition.type) {
                    Picker(String(localized: "Direction"), selection: Binding(get: { transition.option }, set: { option in
                        setTransition(type: transition.type, option: option)
                    })) {
                        ForEach(Self.directions, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .accessibilityIdentifier("inspector.slide.direction")
                }
                if let transition, transition.type != 0 {
                    Stepper(value: Binding(get: { Double(durationMs) / 1000 }, set: { seconds in
                        setTransition(type: transition.type, option: transition.option, durationMs: Int((seconds * 1000).rounded()))
                    }), in: 0.25...10, step: 0.25) {
                        LabeledContent(String(localized: "Duration"), value: Duration.milliseconds(durationMs).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 2))))
                    }
                    .accessibilityIdentifier("inspector.slide.duration")
                }
                Button(String(localized: "Apply to All Slides")) {
                    setTransition(type: transition?.type ?? 0, option: transition?.option ?? 0, all: true)
                    model.run { [transition] in
                        try $0.setSlideAdvance(onClick: transition?.onClick ?? true, after: transition?.advanceAfter ?? false,
                                               afterMs: transition?.afterMs ?? 0, all: true)
                    }
                }
                .accessibilityIdentifier("inspector.slide.applyAll")
            }
            Section(String(localized: "Slideshow")) {
                Toggle(String(localized: "Next Slide on Tap"), isOn: Binding(get: { transition?.onClick ?? true }, set: { onClick in
                    setAdvance(onClick: onClick, after: transition?.advanceAfter ?? false, afterMs: transition?.afterMs ?? 0)
                }))
                .accessibilityIdentifier("inspector.slide.onTap")
                Toggle(String(localized: "Next Slide Automatically"), isOn: Binding(get: { transition?.advanceAfter ?? false }, set: { after in
                    setAdvance(onClick: transition?.onClick ?? true, after: after, afterMs: max(transition?.afterMs ?? 0, 5000))
                }))
                .accessibilityIdentifier("inspector.slide.automatically")
                if let transition, transition.advanceAfter {
                    Stepper(value: Binding(get: { transition.afterMs / 1000 }, set: { seconds in
                        setAdvance(onClick: transition.onClick, after: true, afterMs: seconds * 1000)
                    }), in: 0...600) {
                        LabeledContent(String(localized: "After"), value: Duration.seconds(transition.afterMs / 1000).formatted(.units(allowed: [.minutes, .seconds])))
                    }
                    .accessibilityIdentifier("inspector.slide.after")
                }
            }
            Section {
                Picker(String(localized: "Slide Size"), selection: Binding(get: { settings.wide }, set: { wide in
                    model.run { try $0.setSlideSize(wide: wide) }
                })) {
                    Text(String(localized: "Standard (4:3)")).tag(false)
                    Text(String(localized: "Widescreen (16:9)")).tag(true)
                }
                .accessibilityIdentifier("inspector.slide.size")
                NavigationLink {
                    NotesEditor(model: model, text: slide?.notes ?? "")
                } label: {
                    LabeledContent(String(localized: "Presenter Notes"), value: slide?.notes.isEmpty == false ? slide?.notes ?? "" : "")
                        .lineLimit(1)
                }
                .accessibilityIdentifier("inspector.slide.notes")
                if let showNotes = model.showNotes {
                    Toggle(String(localized: "Notes Below Slide"), isOn: Binding(get: { model.notesShown }, set: showNotes))
                        .accessibilityIdentifier("inspector.slide.showNotes")
                }
            }
        }
        .task(id: model.state) { await load() }
    }

    private var durationMs: Int { settings.slide?.transition.map { $0.durationMs > 0 ? $0.durationMs : 700 } ?? 700 }

    private func setTransition(type: Int, option: Int, durationMs: Int? = nil, all: Bool = false) {
        let duration = durationMs ?? self.durationMs
        model.run { try $0.setTransition(type: type, option: option, durationMs: duration, all: all) }
    }

    private func setAdvance(onClick: Bool, after: Bool, afterMs: Int) {
        model.run { try $0.setSlideAdvance(onClick: onClick, after: after, afterMs: afterMs, all: false) }
    }

    private func load() async {
        let loaded: SlideSettings? = await withCheckedContinuation { continuation in
            model.query { session in
                guard let session else { return continuation.resume(returning: nil) }
                let state = try? session.state()
                let slides = (try? session.slides()) ?? []
                let size = try? session.slideSize()
                let page = state?.currentPage ?? -1
                continuation.resume(returning: SlideSettings(
                    slide: slides.indices.contains(page) ? slides[page] : nil, layouts: (try? session.layouts()) ?? [],
                    background: session.slideBackground(), wide: size.map { $0.widthMm / $0.heightMm > 1.5 } ?? true))
            }
        }
        if let loaded { settings = loaded }
    }
}

/// The current slide's presenter notes, saved when leaving
private struct NotesEditor: View {
    let model: InspectorModel
    @State var text: String
    @State private var original: String?

    var body: some View {
        TextEditor(text: $text)
            .padding(.horizontal)
            .accessibilityIdentifier("inspector.slide.notesText")
            .navigationTitle(String(localized: "Presenter Notes"))
            .onAppear { if original == nil { original = text } }
            .onDisappear {
                guard text != original else { return }
                original = text
                model.run { [text] in try $0.setNotes(text) }
            }
    }
}
#endif
