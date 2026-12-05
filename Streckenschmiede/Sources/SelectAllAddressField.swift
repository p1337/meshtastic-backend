import SwiftUI
import UIKit

/// Native iOS address entry: select the complete existing value on focus,
/// including for dictation, and provide the standard clear button.
struct SelectAllAddressField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    @Binding var focused: Bool
    var returnKey: UIReturnKeyType = .search
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.borderStyle = .none
        field.clearButtonMode = .whileEditing
        field.autocorrectionType = .no
        field.autocapitalizationType = .words
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text && field.markedTextRange == nil { field.text = text }
        field.placeholder = placeholder
        field.accessibilityLabel = placeholder
        field.returnKeyType = returnKey
        if focused != field.isFirstResponder {
            DispatchQueue.main.async { [weak field, weak coordinator = context.coordinator] in
                guard let field, let coordinator, field.window != nil else { return }
                if coordinator.parent.focused && !field.isFirstResponder { field.becomeFirstResponder() }
                else if !coordinator.parent.focused && field.isFirstResponder { field.resignFirstResponder() }
            }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SelectAllAddressField
        init(_ parent: SelectAllAddressField) { self.parent = parent }

        @objc func changed(_ field: UITextField) {
            let value = field.text ?? ""
            if parent.text != value { parent.text = value }
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            parent.focused = true
            let original = field.text ?? ""
            guard !original.isEmpty else { return }
            // Defer selection until UIKit has positioned the insertion point
            // for the original tap. Do not select if the user has typed meanwhile.
            DispatchQueue.main.async { [weak field] in
                guard let field, field.isFirstResponder, field.text == original else { return }
                field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
            }
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            if parent.focused { parent.focused = false }
        }

        func textFieldShouldClear(_ field: UITextField) -> Bool {
            field.text = ""
            changed(field)
            return false
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }
}
