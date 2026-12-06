import AppKit

/// `LivePreviewExtension` that renders inactive GFM pipe tables via `TableOverlayView` and GFM footnotes
/// while preserving `NSTextStorage.string` as 100% pure Markdown.
@MainActor
public final class GFMTableFootnoteExtension: LivePreviewExtension {
    public weak var editorView: NoteEditorView?
    private var inactiveTables: [(table: GFMTable, metrics: TableOverlayView.LayoutMetrics)] = []
    private var overlayViews: [TableOverlayView] = []
    private var lastBaseFontSize: CGFloat = PreferencesDefaults.editorFontSize
    private var lastAppliedWidth: CGFloat = 0
    private var theme: AppTheme = .system

    public init(editorView: NoteEditorView? = nil) {
        self.editorView = editorView
    }

    public func updateTheme(_ theme: AppTheme) {
        self.theme = theme
    }

    public func applyAdditionalPreview(
        to textStorage: NSTextStorage,
        note: ParsedMarkdownNote,
        activeRange: NSRange,
        baseFontSize: CGFloat
    ) {
        lastBaseFontSize = baseFontSize
        let tables = GFMTableParser.parse(in: note)
        let availableWidth = effectiveAvailableWidth()

        var nextInactiveTables: [(GFMTable, TableOverlayView.LayoutMetrics)] = []

        for table in tables {
            if isTableActive(table, activeRange: activeRange) {
                let baseFont = NSFont.systemFont(ofSize: baseFontSize)
                textStorage.setAttributes(
                    [
                        .font: baseFont,
                        .foregroundColor: theme.palette.text,
                        .paragraphStyle: NSParagraphStyle.default
                    ],
                    range: table.fullRange
                )
            } else {
                let metrics = TableOverlayView.layoutMetrics(
                    for: table,
                    availableWidth: availableWidth,
                    baseFontSize: baseFontSize
                )
                applyInactiveTableAttributes(
                    table,
                    metrics: metrics,
                    to: textStorage
                )
                nextInactiveTables.append((table, metrics))
            }
        }

        inactiveTables = nextInactiveTables
        rebuildTableOverlays(baseFontSize: baseFontSize)

        let footnotes = GFMFootnoteParser.parse(in: note, tables: tables)
        for def in footnotes.definitions where !LivePreviewStyler.isRangeActive(def.lineRange, activeRange: activeRange) {
            applyInactiveFootnoteDefinition(def, to: textStorage, baseFontSize: baseFontSize)
        }
        for ref in footnotes.references where !LivePreviewStyler.isRangeActive(ref.fullRange, activeRange: activeRange) {
            applyInactiveFootnoteReference(ref, to: textStorage, baseFontSize: baseFontSize)
        }
    }

    /// Re-runs table layout if editor width changed while inactive tables exist, then syncs overlay frames.
    public func handleLayoutChange(in editorView: NoteEditorView) {
        guard !editorView.hasMarkedText() else { return }
        let currentWidth = effectiveAvailableWidth()
        if !inactiveTables.isEmpty, abs(currentWidth - lastAppliedWidth) > 1 {
            lastAppliedWidth = currentWidth
            editorView.livePreviewController.applyIfAllowed(to: editorView)
        }
        syncTableOverlayFrames()
    }

    /// Re-synchronizes `TableOverlayView` subview frames with current `NSLayoutManager` geometry.
    public func syncTableOverlayFrames() {
        guard let editorView,
              !editorView.hasMarkedText(),
              let layoutManager = editorView.layoutManager,
              let textContainer = editorView.textContainer,
              let storage = editorView.textStorage else {
            return
        }

        if inactiveTables.isEmpty {
            removeAllOverlays()
            return
        }

        lastAppliedWidth = effectiveAvailableWidth()
        layoutManager.ensureLayout(for: textContainer)
        let origin = editorView.textContainerOrigin
        let padding = textContainer.lineFragmentPadding

        for (index, item) in inactiveTables.enumerated() where index < overlayViews.count {
            let line0 = item.table.lineRanges[0]
            guard NSMaxRange(line0) <= storage.length else { continue }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: line0, actualCharacterRange: nil)
            guard glyphRange.location < layoutManager.numberOfGlyphs else { continue }
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let overlay = overlayViews[index]
            overlay.frame = NSRect(
                x: origin.x + padding,
                y: origin.y + lineRect.minY,
                width: item.metrics.totalSize.width,
                height: item.metrics.totalSize.height
            )
        }
    }

    private func applyInactiveTableAttributes(
        _ table: GFMTable,
        metrics: TableOverlayView.LayoutMetrics,
        to textStorage: NSTextStorage
    ) {
        let metadata = JotTableMetadata(table: table)
        let lineCount = table.lineRanges.count
        for (idx, lineRange) in table.lineRanges.enumerated() {
            let style = NSMutableParagraphStyle()
            if idx == 0 {
                style.minimumLineHeight = metrics.totalSize.height
                style.maximumLineHeight = metrics.totalSize.height
                style.paragraphSpacingBefore = 0
                style.paragraphSpacing = 0
                style.lineSpacing = 0
            } else {
                style.minimumLineHeight = 0.01
                style.maximumLineHeight = 0.01
                style.paragraphSpacingBefore = 0
                style.paragraphSpacing = (idx == lineCount - 1) ? 6 : 0
                style.lineSpacing = 0
            }
            textStorage.setAttributes(
                [
                    .font: LivePreviewStyler.hiddenFont,
                    .foregroundColor: NSColor.clear,
                    .paragraphStyle: style,
                    .jotSyntaxHidden: true,
                    .jotTable: metadata
                ],
                range: lineRange
            )
        }

        // Also hide newline separators inside table.fullRange so intermediate lines collapse cleanly
        if table.fullRange.length > 0 {
            textStorage.addAttributes(
                [
                    .font: LivePreviewStyler.hiddenFont,
                    .foregroundColor: NSColor.clear,
                    .jotSyntaxHidden: true,
                    .jotTable: metadata
                ],
                range: table.fullRange
            )
        }
    }

    private func rebuildTableOverlays(baseFontSize: CGFloat) {
        removeAllOverlays()
        guard let editorView, !inactiveTables.isEmpty else { return }

        let availableWidth = effectiveAvailableWidth()
        for (table, _) in inactiveTables {
            let overlay = TableOverlayView(
                table: table,
                availableWidth: availableWidth,
                baseFontSize: baseFontSize,
                theme: theme
            ) { [weak editorView] _, _, charOffset in
                guard let editorView, !editorView.hasMarkedText() else { return }
                if let window = editorView.window {
                    window.makeFirstResponder(editorView)
                }
                let maxLen = (editorView.string as NSString).length
                let safeOffset = min(max(0, charOffset), maxLen)
                editorView.setSelectedRange(NSRange(location: safeOffset, length: 0))
            }
            editorView.addSubview(overlay)
            overlayViews.append(overlay)
        }
    }

    private func removeAllOverlays() {
        for overlay in overlayViews {
            overlay.removeFromSuperview()
        }
        overlayViews.removeAll()
    }

    private func effectiveAvailableWidth() -> CGFloat {
        guard let editorView else { return 480 }
        let insetWidth = editorView.textContainerInset.width * 2
        let containerPadding = (editorView.textContainer?.lineFragmentPadding ?? 5) * 2
        let viewWidth = editorView.bounds.width - insetWidth - containerPadding
        let containerWidth = (editorView.textContainer?.size.width ?? 0) - containerPadding
        let width = max(viewWidth, containerWidth)
        return max(200, width)
    }

    private func isTableActive(_ table: GFMTable, activeRange: NSRange) -> Bool {
        table.lineRanges.contains { LivePreviewStyler.isRangeActive($0, activeRange: activeRange) }
    }

    private func applyInactiveFootnoteDefinition(
        _ def: GFMFootnoteDefinition,
        to textStorage: NSTextStorage,
        baseFontSize: CGFloat
    ) {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 0
        style.headIndent = 16
        style.paragraphSpacingBefore = 2
        style.paragraphSpacing = 2

        let metadata = JotFootnoteDefinitionMetadata(
            id: def.id,
            lineRange: def.lineRange,
            contentRange: def.contentRange
        )

        textStorage.addAttributes(
            [
                .paragraphStyle: style,
                .jotFootnoteDefinition: metadata
            ],
            range: def.lineRange
        )

        LivePreviewStyler.hideSyntax(in: def.openBracketRange, of: textStorage)
        LivePreviewStyler.hideSyntax(in: def.closeBracketRange, of: textStorage)

        let labelFont = NSFont.systemFont(ofSize: max(10, (baseFontSize * 0.85).rounded()), weight: .semibold)
        let palette = theme.palette
        textStorage.addAttributes(
            [
                .font: labelFont,
                .foregroundColor: palette.link
            ],
            range: def.idRange
        )
        textStorage.addAttributes(
            [
                .font: labelFont,
                .foregroundColor: palette.secondaryText
            ],
            range: def.colonRange
        )

        guard def.contentRange.length > 0 else { return }
        let footnoteSize = max(11, (baseFontSize * 0.88).rounded())
        textStorage.enumerateAttributes(in: def.contentRange, options: []) { attrs, subrange, _ in
            if (attrs[.jotSyntaxHidden] as? Bool) == true {
                return
            }
            if let existingFont = attrs[.font] as? NSFont {
                let scaledFont: NSFont
                if existingFont.isFixedPitch {
                    scaledFont = NSFont.monospacedSystemFont(ofSize: max(10, (footnoteSize * 0.93).rounded()), weight: .regular)
                } else {
                    let traits = NSFontManager.shared.traits(of: existingFont)
                    var converted = NSFont.systemFont(ofSize: footnoteSize)
                    if traits.contains(.boldFontMask) {
                        converted = NSFontManager.shared.convert(converted, toHaveTrait: .boldFontMask)
                    }
                    if traits.contains(.italicFontMask) {
                        converted = NSFontManager.shared.convert(converted, toHaveTrait: .italicFontMask)
                    }
                    scaledFont = converted
                }
                textStorage.addAttribute(.font, value: scaledFont, range: subrange)
            }
            if attrs[.link] == nil {
                textStorage.addAttribute(.foregroundColor, value: palette.secondaryText, range: subrange)
            }
        }
    }

    private func applyInactiveFootnoteReference(
        _ ref: GFMFootnoteReference,
        to textStorage: NSTextStorage,
        baseFontSize: CGFloat
    ) {
        LivePreviewStyler.hideSyntax(in: ref.openMarkerRange, of: textStorage)
        LivePreviewStyler.hideSyntax(in: ref.closeMarkerRange, of: textStorage)

        let supSize = max(9, (baseFontSize * 0.72).rounded())
        let supFont = NSFont.systemFont(ofSize: supSize, weight: .semibold)
        let baselineOffset = (baseFontSize * 0.34).rounded()
        let metadata = JotFootnoteReferenceMetadata(
            id: ref.id,
            fullRange: ref.fullRange,
            idRange: ref.idRange
        )

        textStorage.addAttribute(.jotFootnoteReference, value: metadata, range: ref.fullRange)
        textStorage.addAttributes(
            [
                .font: supFont,
                .baselineOffset: baselineOffset,
                .foregroundColor: theme.palette.link
            ],
            range: ref.idRange
        )
    }
}
