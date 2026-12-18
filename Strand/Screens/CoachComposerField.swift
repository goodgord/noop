#if os(iOS)
import SwiftUI
import UIKit
import StrandDesign

/// The Coach composer on iOS: a UIKit text view in place of SwiftUI's `TextField(axis: .vertical)`.
///
/// That `TextField` froze the app in a Coach conversation (iOS 27.2, Time Profiler trace, 19 Dec
/// 2026). After a keystroke, the keyboard's autocorrect task asked for the field's window. Walking the
/// responder chain made SwiftUI update its view graph inside that task, and the update wrote the draft
/// back into the text view. Setting the text moved the selection, and the keyboard then waited for its
/// own task queue to drain. The queue could not drain, because the waiting call was running inside one
/// of its tasks, so the main thread stayed in that wait. A write of an out-of-date draft is also the
/// likely reason typed text sometimes vanished from the field.
///
/// This view writes text into the text view only when the binding holds something different from what
/// the view shows (a send clearing the draft, or a voice transcript), and never while the keyboard has
/// marked text in progress. Typing therefore never causes a write back into the view.
struct CoachComposerField: UIViewRepresentable {
    let placeholder: String
    let accessibilityLabel: String
    @Binding var text: String
    @Binding var isFocused: Bool
    var maxLines: Int = 5
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ComposerTextView {
        let view = ComposerTextView()
        view.delegate = context.coordinator
        view.font = StrandFont.bodyUIFont
        view.adjustsFontForContentSizeCategory = true
        view.textColor = UIColor(StrandPalette.textPrimary)
        view.tintColor = UIColor(StrandPalette.accent)
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        // Return sends, as the TextField's `onSubmit` did.
        view.returnKeyType = .send
        view.accessibilityLabel = accessibilityLabel
        view.placeholderLabel.text = placeholder
        view.placeholderLabel.font = StrandFont.bodyUIFont
        view.placeholderLabel.textColor = UIColor(StrandPalette.textTertiary)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.text = text
        return view
    }

    func updateUIView(_ view: ComposerTextView, context: Context) {
        context.coordinator.parent = self
        if view.markedTextRange == nil, view.text != text {
            view.text = text
        }
        // Focus changes are deferred to the next turn of the run loop, so they never run inside a
        // SwiftUI update or a keyboard task.
        if isFocused, !view.isFirstResponder, view.window != nil {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        } else if !isFocused, view.isFirstResponder {
            DispatchQueue.main.async { view.resignFirstResponder() }
        }
    }

    /// One line tall when empty, growing with the text up to `maxLines`, then scrolling inside.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposerTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let lineHeight = ceil(uiView.font?.lineHeight ?? 20)
        let maxHeight = lineHeight * CGFloat(maxLines)
        let scrolls = fit.height > maxHeight
        if uiView.isScrollEnabled != scrolls {
            DispatchQueue.main.async { uiView.isScrollEnabled = scrolls }
        }
        return CGSize(width: width, height: min(max(fit.height, lineHeight), maxHeight))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CoachComposerField

        init(_ parent: CoachComposerField) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? ComposerTextView)?.updatePlaceholder()
            if parent.text != textView.text { parent.text = textView.text }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange,
                      replacementText replacement: String) -> Bool {
            guard replacement == "\n" else { return true }
            parent.onSubmit()
            return false
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused { parent.isFocused = false }
        }
    }

    /// A text view with a placeholder label, shown while the text is empty.
    final class ComposerTextView: UITextView {
        let placeholderLabel = UILabel()

        init() {
            super.init(frame: .zero, textContainer: nil)
            placeholderLabel.adjustsFontForContentSizeCategory = true
            placeholderLabel.isAccessibilityElement = false
            placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(placeholderLabel)
            NSLayoutConstraint.activate([
                placeholderLabel.leadingAnchor.constraint(equalTo: frameLayoutGuide.leadingAnchor),
                placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: frameLayoutGuide.trailingAnchor),
                placeholderLabel.topAnchor.constraint(equalTo: frameLayoutGuide.topAnchor),
            ])
        }

        required init?(coder: NSCoder) { nil }

        override var text: String! {
            didSet { updatePlaceholder() }
        }

        func updatePlaceholder() {
            placeholderLabel.isHidden = !(text ?? "").isEmpty
        }
    }
}
#endif
