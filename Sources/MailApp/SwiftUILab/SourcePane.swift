import SwiftUI

struct SourcePane: View {
    let lab: LabSession
    @Binding var visible: Bool
    @State private var copied: String?
    @State private var showDefinition = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var definition: String? {
        switch lab.lesson {
        case .buttons where lab.button.style.custom: lab.button.styleExample
        case .theme: lab.themeSource
        default: nil
        }
    }

    var body: some View {
        let usage = lab.example(reduceMotion: reduceMotion)
        let example = showDefinition ? definition ?? usage : usage
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Button {
                    visible.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: visible ? "chevron.down" : "chevron.right")
                            .accessibilityHidden(true)
                            .font(.caption.bold())
                        Text("Swift excerpt").font(.headline)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityValue(visible ? "Expanded" : "Collapsed")
                if visible, definition != nil {
                    Picker("Swift code", selection: $showDefinition) {
                        Text("Usage").tag(false)
                        Text(lab.lesson == .theme ? "Theme.swift" : "Style").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .labelsHidden()
                    .fixedSize()
                }
                if lab.lesson == .motion {
                    Text("expanded = \(lab.expanded.description)   saved = \(lab.saved.contains(.ridge).description)")
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if lab.lesson == .theme {
                    copyButton("Copy theme", code: lab.themeSource)
                        .help("Copy a complete SwiftUI theme, button style and example view")
                } else {
                    copyButton("Copy", code: example)
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            if visible {
                GeometryReader { geometry in
                    ScrollView([.horizontal, .vertical]) {
                        HStack(alignment: .top, spacing: 16) {
                            let count = example.components(separatedBy: "\n").count
                            Text((1...count).map(String.init).joined(separator: "\n"))
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.trailing)
                                .accessibilityHidden(true)
                            Text(highlight(example)).textSelection(.enabled)
                        }
                        .font(.system(.body, design: .monospaced))
                        .lineSpacing(3)
                        .padding(.horizontal, 22)
                        .padding(.bottom, 14)
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .id(showDefinition)
                }
                .id(lab.lesson)
                .frame(height: lab.lesson == .layout || lab.lesson == .modifiers ? 146 : 183)
            }
        }
        .background(Color.paper)
        .onChange(of: example) { copied = nil }
        .onChange(of: lab.lesson) { showDefinition = false }
        .onChange(of: lab.button.style.custom) { showDefinition = false }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = nil
        }
    }

    private func copyButton(_ title: String, code: String) -> some View {
        Button(copied == title ? "Copied" : title, systemImage: copied == title ? "checkmark" : "doc.on.doc") {
            let board = NSPasteboard.general
            board.clearContents()
            if board.setString(code, forType: .string) { copied = title }
        }
        .font(.callout)
        .buttonStyle(.borderless)
    }

    private func highlight(_ source: String) -> AttributedString {
        var result = AttributedString(source)
        let tokens =
            /"[^"\n]*"|@\w+|\b(?:let|private|var|if|true|false|nil|struct|func)\b|\b[A-Z]\w*|\.\w+|\b\d+(\.\d+)?/
        for match in source.matches(of: tokens) {
            guard let range = Range(match.range, in: result) else { continue }
            let token = source[match.range]
            let color: Color
            switch token.first {
            case "\"": color = .red
            case ".": color = .indigo
            case let first? where first.isNumber: color = .blue
            case let first? where first.isUppercase: color = .teal
            default: color = .purple
            }
            result[range].foregroundColor = color.mix(with: .primary, by: scheme == .dark ? 0.36 : 0.24)
        }
        return result
    }
}
