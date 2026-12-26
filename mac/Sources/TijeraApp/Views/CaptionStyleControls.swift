import AppKit
import SwiftUI
import TijeraCore

/// Cómo se ven los subtítulos. Vale para todos.
struct CaptionStyleControls: View {
    let model: EditorModel
    let style: CaptionStyle
    @FocusState private var isWritingSize: Bool

    var body: some View {
        ScrollView {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text(L("captions.size")).accessibilityHidden(true)
                    HStack(spacing: 8) {
                        TextField("", value: fontSize, format: .number.precision(.fractionLength(0)))
                            .focused($isWritingSize)
                            .onSubmit { isWritingSize = false }
                            .onExitCommand { isWritingSize = false }
                            .multilineTextAlignment(.trailing)
                            .frame(width: 46)
                            .accessibilityLabel(L("captions.size"))
                        Slider(value: fontSize, in: CaptionStyle.fontSizes).accessibilityLabel(L("captions.size"))
                    }
                    .help(L("captions.size.help"))
                }
                GridRow {
                    Text(L("captions.position")).accessibilityHidden(true)
                    PositionPicker(position: style.position) { position in model.editStyle(\.position) { $0.choose(position) } }
                }
                GridRow {
                    Text(L("captions.textColor")).accessibilityHidden(true)
                    ColorPicker(L("captions.textColor"), selection: color(\.textColor), supportsOpacity: false).labelsHidden()
                }
                GridRow {
                    Text(L("captions.background")).accessibilityHidden(true)
                    HStack(spacing: 8) {
                        Toggle(L("captions.background"), isOn: Binding { style.hasBackground } set: { value in model.editStyle(\.hasBackground) { $0.hasBackground = value } })
                            .labelsHidden()
                            .help(L("captions.background"))
                        if style.hasBackground {
                            ColorPicker(L("captions.backgroundColor"), selection: color(\.backgroundColor)).labelsHidden().help(L("captions.backgroundColor"))
                        }
                    }
                }
                GridRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle(L("captions.adapts"), isOn: Binding { style.adaptsColor } set: { value in model.editStyle(\.adaptsColor) { $0.adaptsColor = value } })
                            .help(L("captions.adapts"))
                        Text(L(style.adaptsColor && model.smartColorActs != nil ? (model.smartColorActs! ? "captions.adapts.acting" : "captions.adapts.resting") : "captions.adapts.help"))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .gridCellColumns(2)
                }
            }
            .toggleStyle(.checkbox)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: .infinity)
    }

    private var fontSize: Binding<Double> {
        Binding { style.fontSize } set: { value in
            model.editStyle(\.fontSize) { $0.fontSize = value.rounded().clamped(to: CaptionStyle.fontSizes) }
        }
    }

    private func color(_ part: WritableKeyPath<CaptionStyle, CaptionColor> & Sendable) -> Binding<Color> {
        Binding {
            let color = style[keyPath: part]
            return Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
        } set: { value in
            guard let color = NSColor(value).usingColorSpace(.sRGB) else { return }
            let new = CaptionColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alphaComponent)
            model.editStyle(part) { $0[keyPath: part] = new }
        }
    }
}

/// El menú de posiciones. Es de AppKit porque los menús de SwiftUI no enseñan ayudas en cada opción.
struct PositionPicker: NSViewRepresentable {
    let position: CaptionStyle.Position
    let onChange: (CaptionStyle.Position) -> Void

    func makeNSView(context: Context) -> Control { Control() }

    func updateNSView(_ control: Control, context: Context) {
        control.onChange = onChange
        control.show(position)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Control, context: Context) -> CGSize? { nsView.intrinsicContentSize }

    final class Control: NSPopUpButton {
        private static let positions = CaptionStyle.Position.allCases
        var onChange: (CaptionStyle.Position) -> Void = { _ in }

        init() {
            super.init(frame: .zero, pullsDown: false)
            addItems(withTitles: Self.positions.map { L("captions.position.\($0.rawValue)") })
            item(at: Self.positions.firstIndex(of: .custom)!)?.toolTip = L("captions.dragHint")
            setAccessibilityLabel(L("captions.position"))
            target = self
            action = #selector(change)
        }

        required init?(coder: NSCoder) { nil }

        func show(_ position: CaptionStyle.Position) {
            selectItem(at: Self.positions.firstIndex(of: position)!)
            toolTip = position == .custom ? L("captions.dragHint") : nil
        }

        @objc private func change() { onChange(Self.positions[indexOfSelectedItem]) }
    }
}
