import SwiftUI

enum GalleryLetter: String, CaseIterable {
    case radio = "Midnight radio"
    case doors = "Doors at eight"
    case proofs = "Poster proofs"
    case friday = "Friday’s set list"

    var sender: String {
        switch self {
        case .radio: "Mina Park"
        case .doors: "Luca Flores"
        case .proofs: "Studio Kite"
        case .friday: "June Ellis"
        }
    }

    var time: String {
        switch self {
        case .radio: "10:24 AM"
        case .doors: "9:41 AM"
        case .proofs: "8:06 AM"
        case .friday: "Yesterday"
        }
    }

    var message: String {
        switch self {
        case .radio:
            """
            The station gave us the midnight slot on Friday. I’d love to open with that live take from the rooftop.

            Can you send me the mix with the rain still in it? That’s my favorite part.
            """
        case .doors:
            """
            We can get into the hall at six for sound check. Doors open at eight, so there’s time for dinner in between.

            Should I save a spot on the guest list for your sister?
            """
        case .proofs:
            """
            We printed the first batch this morning. The blue looks even better on the uncoated stock.

            Can you swing by the studio to pick a color before we run the rest?
            """
        case .friday:
            """
            I swapped the last two songs so we can end with the horn section. It felt good in rehearsal.

            Are you still up for sitting in on keys for the encore?
            """
        }
    }
}

struct GalleryInbox {
    var design: InboxDesign = .quiet
    var selected: GalleryLetter = .radio
    var starred: Set<GalleryLetter> = [.proofs]
    var drafts: [GalleryLetter: String] = [:]
    var replying = false

    var draft: String {
        get { drafts[selected, default: ""] }
        set { drafts[selected] = newValue.isEmpty ? nil : newValue }
    }

    mutating func select(_ letter: GalleryLetter) {
        if selected != letter {
            selected = letter
            replying = false
        }
    }

    mutating func step(_ direction: Int) {
        let letters = GalleryLetter.allCases
        guard let index = letters.firstIndex(of: selected) else { return }
        select(letters[(index + direction + letters.count) % letters.count])
    }
}

struct InboxGallery: View {
    @Binding var inbox: GalleryInbox
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 24) {
                Button("SwiftUI Lab", systemImage: "chevron.left", action: close)
                    .buttonStyle(.plain)
                    .font(.headline)
                Spacer()
                choices("Minimalist", [.quiet, .folio])
                choices("Maximalist", [.press, .prism])
                Spacer()
                Button("Reset inbox", systemImage: "arrow.counterclockwise") {
                    inbox = GalleryInbox(design: inbox.design)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Reset the sample inbox and drafts")
            }
            .padding(.leading, 84)
            .padding(.trailing, 24)
            .frame(height: 56)
            .background(.regularMaterial)
            Divider()
            GalleryCanvas(inbox: $inbox)
        }
    }

    private func choices(_ name: String, _ designs: [InboxDesign]) -> some View {
        HStack(spacing: 10) {
            Text(name).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                ForEach(designs, id: \.self) { design in
                    let active = design == inbox.design
                    Button {
                        inbox.design = design
                    } label: {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [design.ground, design.accent],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
                                )
                                .frame(width: 14, height: 14)
                                .overlay { Circle().strokeBorder(.primary.opacity(0.12)) }
                            Text(design.rawValue).fontWeight(active ? .semibold : .regular)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(active ? Color.primary.opacity(0.1) : .clear, in: .rect(cornerRadius: 7))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }
}

struct GalleryCanvas: View {
    @Binding var inbox: GalleryInbox

    var body: some View {
        Group {
            switch inbox.design {
            case .quiet: QuietInbox(inbox: $inbox)
            case .folio: FolioInbox(inbox: $inbox)
            case .press: PressInbox(inbox: $inbox)
            case .prism: PrismInbox(inbox: $inbox)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(inbox.design.ink)
        .background(inbox.design.ground)
        .environment(\.colorScheme, inbox.design == .prism ? .dark : .light)
        .clipped()
    }
}

struct LetterControls: View {
    @Binding var inbox: GalleryInbox

    var body: some View {
        HStack(spacing: 15) {
            Button("Previous message", systemImage: "chevron.left") { inbox.step(-1) }
                .help("Previous message")
            Button("Next message", systemImage: "chevron.right") { inbox.step(1) }
                .help("Next message")
        }
        .font(.title3.weight(.medium))
        .labelStyle(.iconOnly)
    }
}

struct LetterStar: View {
    @Binding var inbox: GalleryInbox
    let letter: GalleryLetter

    var body: some View {
        let marked = inbox.starred.contains(letter)
        let title = marked ? "Unstar \(letter.rawValue)" : "Star \(letter.rawValue)"
        Button(title, systemImage: marked ? "star.fill" : "star") {
            inbox.starred[includes: letter].toggle()
        }
        .labelStyle(.iconOnly)
        .font(.title2)
        .foregroundStyle(marked ? inbox.design.accent : inbox.design.ink.opacity(0.58))
        .help(title)
    }
}

struct LetterActions: View {
    @Binding var inbox: GalleryInbox

    var body: some View {
        HStack(spacing: 12) {
            if inbox.replying {
                TextField("Draft reply to \(inbox.selected.sender)", text: $inbox.draft)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .padding(11)
                    .background(inbox.design.ink.opacity(0.07), in: .rect(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(inbox.design.ink.opacity(0.3)) }
                    .onSubmit { inbox.replying = false }
                Button("Done") { inbox.replying = false }.font(.headline)
            } else {
                let action = inbox.draft.isEmpty ? "Reply" : "Resume draft"
                Button {
                    inbox.replying = true
                } label: {
                    let label = Label(action, systemImage: "arrowshape.turn.up.left").fixedSize()
                    switch inbox.design {
                    case .quiet:
                        label.font(.title3.weight(.medium)).foregroundStyle(Color.signalBlue)
                    case .folio:
                        label.font(.custom("Baskerville-Italic", size: 23, relativeTo: .title3))
                    case .press:
                        label.font(.custom("AvenirNext-Heavy", size: 17, relativeTo: .headline))
                            .padding(.horizontal, 21).padding(.vertical, 10)
                            .foregroundStyle(Color.pressStock)
                            .background(Color.pressBlue)
                            .pressBorder(offset: 4)
                    case .prism:
                        label.font(.system(.title3, design: .rounded, weight: .bold))
                            .padding(.horizontal, 24).padding(.vertical, 12)
                            .foregroundStyle(Color.midnight)
                            .background(
                                .linearGradient(colors: [.white, .pearl], startPoint: .leading, endPoint: .trailing),
                                in: .capsule)
                    }
                }
            }
        }
        .frame(minHeight: 46, alignment: .leading)
    }
}
