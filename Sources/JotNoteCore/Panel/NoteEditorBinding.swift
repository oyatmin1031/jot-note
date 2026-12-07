import AppKit

/// Wires one window's editor and header to a `NoteController`: editor edits feed autosave, controller reloads
/// replace editor text, state updates the header's Note Title and save status, and title commits rename the Note.
/// Shared by the Capture Panel and every Note Window.
@MainActor
public final class NoteEditorBinding {
    public let editorView: NoteEditorView
    public let headerView: CapturePanelHeaderView
    public private(set) var noteController: NoteController?
    /// Extra observer for state changes (e.g. the window manager's window list).
    public var onStateDidChange: ((NoteState) -> Void)?

    private var isApplyingProgrammaticTextUpdate = false
    private var boundControllerID: ObjectIdentifier?

    public init(editorView: NoteEditorView, headerView: CapturePanelHeaderView) {
        self.editorView = editorView
        self.headerView = headerView

        editorView.onTextChanged = { [weak self] text in
            guard let self, !self.isApplyingProgrammaticTextUpdate else { return }
            self.noteController?.editorTextDidChange(text)
        }
        editorView.onIMECompositionDidEnd = { [weak self] in
            self?.noteController?.imeCompositionDidEnd()
        }
        editorView.onSelectionChanged = { [weak self] in
            self?.noteController?.caretDidMove()
        }
        headerView.onTitleCommitted = { [weak self] title in
            guard let self else { return }
            self.editorView.commitMarkedTextIfNeeded()
            self.noteController?.setTitle(title)
        }
        headerView.onTitleEditingFinished = { [weak self] in
            guard let self else { return }
            self.editorView.window?.makeFirstResponder(self.editorView)
        }
    }

    public func bind(_ controller: NoteController) {
        noteController = controller
        configureEditorImages(using: controller.folderManager)
        let controllerID = ObjectIdentifier(controller)
        if boundControllerID != controllerID {
            boundControllerID = controllerID
            let previousIMECheck = controller.isComposingIME
            controller.isComposingIME = { [weak self] in
                previousIMECheck() || (self?.editorView.hasMarkedText() ?? false)
            }
        }
        controller.isCaretInRange = { [weak self] range in
            guard let selection = self?.editorView.selectedRange() else { return false }
            return selection.location <= NSMaxRange(range) && NSMaxRange(selection) >= range.location
        }
        controller.onStateDidChange = { [weak self] state in
            self?.applyState(state)
        }
        controller.onTextReloaded = { [weak self] reloadedText in
            self?.applyProgrammaticEditorText(reloadedText)
        }
        applyProgrammaticEditorText(controller.text)
        applyState(controller.currentState)
    }

    public func configureEditorImages(using folderManager: NoteFolderManager) {
        editorView.assetManager = AssetManager(folderManager: folderManager)
        editorView.configureImageLivePreview(noteFolderURLProvider: {
            folderManager.noteFolderURL
        })
    }

    private func applyState(_ state: NoteState) {
        headerView.setNoteTitle(state.titleBaseName, isExplicit: state.isTitleExplicit)
        headerView.setSaveStatus(state.saveStatus.displayText)
        onStateDidChange?(state)
    }

    private func applyProgrammaticEditorText(_ text: String) {
        editorView.clearUndoHistory()
        guard editorView.string != text else { return }
        isApplyingProgrammaticTextUpdate = true
        editorView.string = text
        isApplyingProgrammaticTextUpdate = false
        let endLocation = (text as NSString).length
        editorView.setSelectedRange(NSRange(location: endLocation, length: 0))
        editorView.requestLivePreviewPassIfAllowed()
    }
}
