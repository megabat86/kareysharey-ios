import SwiftUI
import UIKit

/// Six code boxes (Cole 11/29/26). Digits only, one per box, and the code goes in once all six are filled.
/// One box is always the highlighted one. Tapping a box highlights it. Typing a digit overwrites the
/// highlighted box and moves the highlight one box right. Delete clears the highlighted box; pressed again
/// on an empty box it steps one box left and clears that one. Nothing ever shifts sideways. The code iOS
/// offers from Messages fills all six. The website's CodeBoxes.jsx behaves the same way.
struct CodeBoxes: View {
    let disabled: Bool
    let onComplete: (String) -> Void

    init(disabled: Bool = false, onComplete: @escaping (String) -> Void) {
        self.disabled = disabled
        self.onComplete = onComplete
    }

    private static let count = 6

    @State private var digits = Array(repeating: "", count: CodeBoxes.count)
    @State private var current = 0             // the highlighted box
    @State private var focused = false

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
        let on = focused && current == i
        return Text(digits[i])
            .font(.title2.weight(.bold).monospacedDigit())
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(on ? Theme.yellow.opacity(0.35) : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(on ? Theme.blue : Theme.line, lineWidth: on ? 2 : 1.5)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                guard !disabled else { return }
                current = i
                focused = true
            }
    }

    private func typed(_ text: String) {
        if text.count >= CodeBoxes.count {
            digits = text.prefix(CodeBoxes.count).map { String($0) }
            current = CodeBoxes.count - 1
        } else {
            for ch in text {
                digits[current] = String(ch)
                if current < CodeBoxes.count - 1 { current += 1 }
            }
        }
        if digits.allSatisfy({ !$0.isEmpty }) { onComplete(digits.joined()) }
    }

    private func backspace() {
        if !digits[current].isEmpty {
            digits[current] = ""
        } else if current > 0 {
            current -= 1
            digits[current] = ""
        }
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
