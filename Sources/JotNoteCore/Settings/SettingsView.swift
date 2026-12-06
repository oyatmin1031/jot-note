import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Clean 3-control Preferences view: Note Folder, Global Shortcut, and Launch at Login.
public struct SettingsView: View {
    @ObservedObject private var model: SettingsModel

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    Text("Note Folder")
                        .font(.body)
                        .gridColumnAlignment(.trailing)

                    HStack(spacing: 8) {
                        Text(abbreviatedPath(model.noteFolderPath))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                            )
                            .help(model.noteFolderPath)

                        Button("Choose...") {
                            model.chooseNoteFolder()
                        }
                    }
                }

                GridRow {
                    Text("Global Shortcut")
                        .font(.body)
                        .gridColumnAlignment(.trailing)

                    ShortcutRecorderButton(
                        shortcut: model.globalShortcut,
                        onStartRecording: {
                            model.pauseGlobalHotkeyForRecording()
                        },
                        onCancelRecording: {
                            model.resumeGlobalHotkeyAfterRecording()
                        },
                        onShortcutRecorded: { newShortcut in
                            model.updateGlobalShortcut(newShortcut)
                        }
                    )
                }

                GridRow {
                    Text("Theme")
                        .font(.body)
                        .gridColumnAlignment(.trailing)

                    Picker("", selection: Binding(
                        get: { model.theme },
                        set: { model.setTheme($0) }
                    )) {
                        ForEach(AppTheme.allCases, id: \.self) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 200, alignment: .leading)
                }

                GridRow {
                    Text("Font")
                        .font(.body)
                        .gridColumnAlignment(.trailing)

                    fontPicker(
                        selection: model.editorFonts.bodyFamily,
                        systemLabel: "System",
                        families: bodyFamilies,
                        onSelect: { model.setBodyFontFamily($0) }
                    )
                }

                GridRow {
                    Text("Code Font")
                        .font(.body)
                        .gridColumnAlignment(.trailing)

                    fontPicker(
                        selection: model.editorFonts.codeFamily,
                        systemLabel: "System Monospaced",
                        families: codeFamilies,
                        onSelect: { model.setCodeFontFamily($0) }
                    )
                }

                GridRow {
                    Text("Inactive Opacity")
                        .font(.body)
                        .gridColumnAlignment(.trailing)

                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { Double(model.inactiveWindowOpacity) },
                                set: { model.setInactiveWindowOpacity(CGFloat($0)) }
                            ),
                            in: Double(PreferencesDefaults.minInactiveWindowOpacity)...Double(PreferencesDefaults.maxInactiveWindowOpacity)
                        )
                        .frame(maxWidth: 160)
                        Text("\(Int((model.inactiveWindowOpacity * 100).rounded()))%")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                    .help("How opaque a window set to fade becomes while it isn't focused. Turn fading on per window with the half-circle button in its header.")
                }

                GridRow {
                    Text("Launch at Login")
                        .font(.body)
                        .gridColumnAlignment(.trailing)

                    Toggle("", isOn: Binding(
                        get: { model.isLaunchAtLoginEnabled },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }

            if let errorMessage = model.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var bodyFamilies: [String] { EditorFonts.availableBodyFamilies() }
    private var codeFamilies: [String] { EditorFonts.availableCodeFamilies() }

    private func fontPicker(
        selection: String?,
        systemLabel: String,
        families: [String],
        onSelect: @escaping (String?) -> Void
    ) -> some View {
        // Empty string tags the system default so the Picker selection stays non-optional.
        Picker("", selection: Binding(
            get: { selection ?? "" },
            set: { onSelect($0.isEmpty ? nil : $0) }
        )) {
            Text(systemLabel).tag("")
            Divider()
            ForEach(families, id: \.self) { family in
                Text(family).font(.custom(family, size: 13)).tag(family)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: 200, alignment: .leading)
    }

    private func abbreviatedPath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

/// Interactive button that captures a new global key + modifier combination when clicked.
private struct ShortcutRecorderButton: View {
    let shortcut: ShortcutSpec
    let onStartRecording: () -> Void
    let onCancelRecording: () -> Void
    let onShortcutRecorded: (ShortcutSpec) -> Void

    @State private var isRecording = false
    @State private var eventMonitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopRecording(cancelled: true)
            } else {
                startRecording()
            }
        } label: {
            Text(isRecording ? "Type shortcut…" : shortcut.displayString)
                .font(.system(.body, design: .rounded).weight(.medium))
                .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                .frame(minWidth: 130)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isRecording ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isRecording ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: isRecording ? 1.5 : 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Global Shortcut")
        .accessibilityValue(isRecording ? "Recording" : shortcut.displayString)
        .onDisappear {
            if isRecording {
                stopRecording(cancelled: true)
            }
        }
    }

    private func startRecording() {
        isRecording = true
        onStartRecording()

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

            if event.keyCode == UInt16(kVK_Escape), flags.isEmpty {
                stopRecording(cancelled: true)
                return nil
            }

            let candidate = ShortcutSpec(keyCode: event.keyCode, cocoaModifiers: flags)
            guard candidate.hasPrimaryModifier else {
                NSSound.beep()
                return nil
            }

            stopRecording(cancelled: false)
            onShortcutRecorded(candidate)
            return nil
        }
    }

    private func stopRecording(cancelled: Bool) {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        isRecording = false
        if cancelled {
            onCancelRecording()
        }
    }
}
