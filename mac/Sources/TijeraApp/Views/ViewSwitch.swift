import AppKit
import SwiftUI

/// Cambia entre el original y el resultado con cortes. Cada lado explica lo que hace al pasar el puntero.
struct ViewSwitch: NSViewRepresentable {
    @Binding var showsOriginal: Bool
    let hasCuts: Bool

    func makeNSView(context: Context) -> Control { Control() }

    func updateNSView(_ control: Control, context: Context) {
        control.onChange = { showsOriginal = $0 }
        control.isEnabled = context.environment.isEnabled
        control.show(original: showsOriginal, hasCuts: hasCuts)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Control, context: Context) -> CGSize? { nsView.intrinsicContentSize }

    // SwiftUI solo admite una ayuda para todo el selector; el control de AppKit, una por lado.
    final class Control: NSSegmentedControl {
        var onChange: (Bool) -> Void = { _ in }

        init() {
            super.init(frame: .zero)
            segmentCount = 2
            trackingMode = .selectOne
            setLabel(L("editor.view.original"), forSegment: 0)
            setLabel(L("editor.view.cuts"), forSegment: 1)
            setAccessibilityLabel(L("editor.view"))
            target = self
            action = #selector(change)
        }

        required init?(coder: NSCoder) { nil }

        func show(original: Bool, hasCuts: Bool) {
            selectedSegment = original ? 0 : 1
            setToolTip(L("editor.original"), forSegment: 0)
            setToolTip(L(hasCuts ? "editor.withCuts" : "editor.noCuts"), forSegment: 1)
        }

        @objc private func change() { onChange(selectedSegment == 0) }
    }
}
