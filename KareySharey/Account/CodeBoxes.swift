import SwiftUI
import UIKit

/// Six code boxes, the same behavior as the website's (Cole 11/29/26). Digits only, one per box, and the
/// code goes in on the 6th digit. The cursor sits after a box: typing fills the next box and moves on,
/// overwriting a digit already there. Delete clears the digit before the cursor and steps back without
/// shifting the others. Tapping a box puts the cursor after its digit; double-tapping selects the digit so
/// the next one typed replaces it. The code iOS offers from Messages fills all six.
struct CodeBoxes: View {
    let disabled: Bool
    let onComplete: (String) -> Void

    init(disabled: Bool = false, onComplete: @escaping (String) -> Void) {
        self.disabled = disabled
        self.onComplete = onComplete
    }

    private static let count = 6

    @State private var digits = Array(repeating: "", count: CodeBoxes.count)
    @State private var pos = 0                 // how many boxes sit before the cursor
    @State private var selected = -1           // a double-tapped box
    @State private var focused = false

    /// The box the cursor is drawn in: the next empty one, or the one whose digit it sits after.
    private var cursorBox: Int {
        if pos < CodeBoxes.count && digits[pos].isEmpty { return pos }
        return max(0, pos - 1)
    }

    var body: some View {
        ZStack {
            CodeKeyInput(focused: $focused, disabled: disabled, onDigits: typed, onBackspace: backspace)
                .frame(width: 1, height: 1)
                .opacity(0.01)
            HStack(spacing: 8) {
                ForEach(0..<CodeBoxes.count, id: \.self) { i in
                    box(i)
                }
            }
        }
        .opacity(disabled ? 0.55 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code from the text")
        .accessibilityValue(digits.joined())
        .onAppear { focused = true }
    }

    private func box(_ i: Int) -> some View {
        let isSelected = selected == i
        let hasCursor = focused && !isSelected && selected < 0 && cursorBox == i
        return ZStack {
            Text(digits[i])
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.ink)
            if hasCursor {
                // the cursor: centered in an empty box, just right of the digit in a filled one
                Rectangle()
                    .fill(Theme.blue)
                    .frame(width: 2, height: 26)
                    .offset(x: digits[i].isEmpty ? 0 : 13)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(isSelected ? Theme.yellow.opacity(0.45) : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(hasCursor || isSelected ? Theme.blue : Theme.line, lineWidth: hasCursor || isSelected ? 2 : 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            guard !disabled else { return }
            if digits[i].isEmpty {
                selected = -1
                pos = i
            } else {
                selected = i
                pos = i
            }
            focused = true
        }
        .onTapGesture {
            guard !disabled else { return }
            selected = -1
            pos = digits[i].isEmpty ? i : i + 1
            focused = true
        }
    }

    private func typed(_ text: String) {
        if text.count >= CodeBoxes.count {
            selected = -1
            digits = text.prefix(CodeBoxes.count).map { String($0) }
            pos = CodeBoxes.count
        } else {
            for ch in text {
                let at = selected >= 0 ? selected : pos
                selected = -1
                guard at < CodeBoxes.count else { break }
                digits[at] = String(ch)
                pos = at + 1
            }
        }
        if digits.allSatisfy({ !$0.isEmpty }) { onComplete(digits.joined()) }
    }

    private func backspace() {
        let p = selected >= 0 ? selected + 1 : pos
        selected = -1
        guard p > 0 else { return }
        digits[p - 1] = ""
        pos = p - 1
    }
}

/// The number pad behind the boxes. A real text field that never holds text: every key press is handed
/// over as it happens, and Delete is always reported, even when there is nothing in the field to delete.
private final class CodeTextField: UITextField {
    var onBackspace: (() -> Void)?

    override func deleteBackward() {
        onBackspace?()
    }

    override func caretRect(for position: UITextPosition) -> CGRect { .zero }
}

private struct CodeKeyInput: UIViewRepresentable {
    @Binding var focused: Bool
    let disabled: Bool
    let onDigits: (String) -> Void
    let onBackspace: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> CodeTextField {
        let field = CodeTextField()
        field.keyboardType = .numberPad
        field.textContentType = .oneTimeCode
        field.autocorrectionType = .no
        field.textColor = .clear
        field.tintColor = .clear
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        let coordinator = context.coordinator
        field.onBackspace = { [weak coordinator] in coordinator?.parent.onBackspace() }
        return field
    }

    func updateUIView(_ field: CodeTextField, context: Context) {
        context.coordinator.parent = self
        field.isEnabled = !disabled
        if focused && !disabled && !field.isFirstResponder {
            DispatchQueue.main.async { field.becomeFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: CodeKeyInput

        init(_ parent: CodeKeyInput) { self.parent = parent }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            let digits = string.filter { $0.isASCII && $0.isNumber }
            if !digits.isEmpty { parent.onDigits(digits) }
            return false
        }

        /// A code filled in from Messages can arrive without the call above; take it from the field.
        @objc func changed(_ field: UITextField) {
            let digits = (field.text ?? "").filter { $0.isASCII && $0.isNumber }
            field.text = ""
            if !digits.isEmpty { parent.onDigits(digits) }
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !parent.focused { parent.focused = true }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if parent.focused { parent.focused = false }
        }
    }
}
