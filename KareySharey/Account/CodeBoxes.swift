import SwiftUI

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
    private static let sentinel = "\u{200B}"   // keeps the hidden field non-empty so Delete is noticed

    @State private var digits = Array(repeating: "", count: CodeBoxes.count)
    @State private var pos = 0                 // how many boxes sit before the cursor
    @State private var selected = -1           // a double-tapped box
    @State private var field = CodeBoxes.sentinel
    @FocusState private var focused: Bool

    private var activeBox: Int {
        if selected >= 0 { return selected }
        if pos < CodeBoxes.count && digits[pos].isEmpty { return pos }
        return max(0, pos - 1)
    }

    var body: some View {
        ZStack {
            TextField("", text: $field)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($focused)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .disabled(disabled)
                .onChange(of: field) { _, new in handle(new) }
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
        let active = focused && activeBox == i
        return Text(digits[i])
            .font(.title2.weight(.bold).monospacedDigit())
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: 52, minHeight: 58)
            .frame(maxWidth: .infinity)
            .background(selected == i ? Theme.yellow.opacity(0.35) : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(active ? Theme.blue : Theme.line, lineWidth: active ? 2 : 1.5)
            )
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard !disabled, !digits[i].isEmpty else { return }
                selected = i
                pos = i
                focused = true
            }
            .onTapGesture {
                guard !disabled else { return }
                selected = -1
                pos = digits[i].isEmpty ? i : i + 1
                focused = true
            }
    }

    private func handle(_ new: String) {
        guard new != CodeBoxes.sentinel else { return }
        let typed = new.filter { $0.isASCII && $0.isNumber }
        if new.isEmpty {
            backspace()
        } else if typed.count >= CodeBoxes.count {
            fill(String(typed.prefix(CodeBoxes.count)))
        } else {
            for ch in typed { type(String(ch)) }
        }
        field = CodeBoxes.sentinel
    }

    private func type(_ digit: String) {
        let at = selected >= 0 ? selected : pos
        selected = -1
        guard at < CodeBoxes.count else { return }
        digits[at] = digit
        pos = at + 1
        submitIfFull()
    }

    private func fill(_ code: String) {
        selected = -1
        digits = code.map { String($0) }
        pos = CodeBoxes.count
        submitIfFull()
    }

    private func backspace() {
        let p = selected >= 0 ? selected + 1 : pos
        selected = -1
        guard p > 0 else { return }
        digits[p - 1] = ""
        pos = p - 1
    }

    private func submitIfFull() {
        if digits.allSatisfy({ !$0.isEmpty }) { onComplete(digits.joined()) }
    }
}
