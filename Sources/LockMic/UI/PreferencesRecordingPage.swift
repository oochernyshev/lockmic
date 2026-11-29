import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PreferencesRecordingPage: View {
    @ObservedObject var preferences: PreferencesStore
    @ObservedObject var recorder: SessionRecorder
    @State private var pickingFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: PreferencesChrome.pageSpacing) {
            PreferencesChrome.sectionCard {
                MicrophoneAccessRow(boxed: false)
                Divider()
                SystemAudioAccessRow(boxed: false)
            }

            PreferencesChrome.sectionCard {
                PreferencesChrome.sectionHeader(L10n.recordingStatusHeader)
                PreferencesChrome.statusRow(
                    title: L10n.recordingStatusSession,
                    text: recorder.isRecording ? L10n.recordingStatusRecording : L10n.recordingStatusIdle,
                    color: recorder.isRecording ? .red : .secondary
                )
                if let error = recorder.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                PreferencesChrome.caption(L10n.recordingMicCaption)
            }

            if recorder.isRecording {
                PreferencesChrome.sectionCard {
                    PreferencesChrome.caption(L10n.recordingMonitorHint)
                }
            }

            PreferencesChrome.sectionCard {
                PreferencesChrome.sectionHeader(L10n.recordingFolderHeader)
                Text(preferences.recordingsFolderDisplayPath)
                    .font(.body.monospaced())
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    prefsTextButton(L10n.recordingFolderChoose) { pickingFolder = true }
                    prefsTextButton(L10n.recordingFolderReveal) { revealRecordingsFolder() }
                    if !preferences.usesDefaultRecordingsFolder {
                        prefsTextButton(L10n.recordingFolderReset) {
                            preferences.resetRecordingsFolder()
                        }
                    }
                }
                PreferencesChrome.caption(L10n.recordingFolderCaption)
            }

            PreferencesChrome.sectionCard {
                HStack(alignment: .firstTextBaseline) {
                    PreferencesChrome.sectionHeader(L10n.recordingQualityHeader)
                    Spacer(minLength: 8)
                    Text(L10n.recordingQualityUnit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                qualityPicker
                Text(qualitySizeEstimate)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                PreferencesChrome.caption(L10n.recordingQualityCaption)
            }

            PreferencesChrome.sectionCard {
                PreferencesChrome.sectionHeader(L10n.recordingSilenceHeader)
                silencePicker
                PreferencesChrome.caption(L10n.recordingSilenceCaption)
            }

            PreferencesChrome.sectionCard {
                PreferencesChrome.sectionHeader(L10n.recordingInputsHeader)
                prefsCheckRow(L10n.recordingFollowDefaultMic, isOn: preferences.followDefaultMic) {
                    preferences.followDefaultMic.toggle()
                    if recorder.isRecording {
                        recorder.setFollowDefaultInput(preferences.followDefaultMic)
                    }
                }
                PreferencesChrome.caption(L10n.recordingFollowDefaultMicCaption)
            }

            PreferencesChrome.sectionCard {
                PreferencesChrome.sectionHeader(L10n.recordingOutputsHeader)
                playbackPicker
                PreferencesChrome.caption(playbackCaption)
            }

            PreferencesChrome.sectionCard {
                PreferencesChrome.sectionHeader(L10n.recordingMonitorTitle)
                prefsCheckRow(L10n.recordingMonitorUnselected, isOn: preferences.monitorUnselectedDevices) {
                    preferences.monitorUnselectedDevices.toggle()
                    recorder.setMonitorUnselectedDevices(preferences.monitorUnselectedDevices)
                }
                PreferencesChrome.caption(L10n.recordingMonitorUnselectedCaption)
            }
        }
        .fileImporter(
            isPresented: $pickingFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            preferences.setRecordingsFolder(url)
        }
    }

    private var qualityPicker: some View {
        ChoiceBar(
            options: RecordingBitRate.allCases.map { .init(value: $0, title: "\($0.rawValue)") },
            selection: preferences.recordingBitRate,
            monospacedDigits: true
        ) { preferences.recordingBitRate = $0 }
    }

    private enum PlaybackMode: CaseIterable, Hashable {
        case followDefault, recordAll, selection
    }

    private var playbackMode: PlaybackMode {
        if preferences.recordAllPlayback { return .recordAll }
        if preferences.followDefaultOutput { return .followDefault }
        return .selection
    }

    private var playbackPicker: some View {
        ChoiceBar(
            options: PlaybackMode.allCases.map { .init(value: $0, title: playbackTitle($0)) },
            selection: playbackMode
        ) { setPlaybackMode($0) }
    }

    private func playbackTitle(_ mode: PlaybackMode) -> String {
        switch mode {
        case .followDefault: return L10n.recordingSystemMixName
        case .recordAll: return L10n.recordingMonitorScopeAll
        case .selection: return L10n.recordingMonitorScopeSelection
        }
    }

    private var playbackCaption: String {
        switch playbackMode {
        case .followDefault: return L10n.recordingPlaybackCaptionDefault
        case .recordAll: return L10n.recordingPlaybackCaptionAll
        case .selection: return L10n.recordingPlaybackCaptionSelection
        }
    }

    private func setPlaybackMode(_ mode: PlaybackMode) {
        switch mode {
        case .followDefault:
            preferences.followDefaultOutput = true
            preferences.recordAllPlayback = false
            if recorder.isRecording {
                recorder.setFollowDefaultOutput(true)
            }
        case .recordAll:
            preferences.recordAllPlayback = true
            preferences.followDefaultOutput = false
            if recorder.isRecording {
                recorder.setRecordAllPlayback(true)
            }
        case .selection:
            preferences.followDefaultOutput = false
            preferences.recordAllPlayback = false
            if recorder.isRecording {
                if recorder.recordsAllPlayback {
                    recorder.setRecordAllPlayback(false)
                } else if recorder.followDefaultOutput {
                    recorder.setFollowDefaultOutput(false)
                }
            }
        }
    }

    private var silencePicker: some View {
        ChoiceBar(
            options: RecordingSilenceTimeout.allCases.map { .init(value: $0, title: silenceTitle($0)) },
            selection: preferences.recordingSilenceTimeout,
            monospacedDigits: true
        ) { preferences.recordingSilenceTimeout = $0 }
    }

    private func silenceTitle(_ option: RecordingSilenceTimeout) -> String {
        switch option {
        case .off: return L10n.recordingSilenceOff
        case .seconds30: return L10n.recordingSilence30s
        case .minutes1: return L10n.recordingSilence1m
        case .minutes2: return L10n.recordingSilence2m
        }
    }

    private var qualitySizeEstimate: String {
        let rate = preferences.recordingBitRate
        return L10n.recordingQualitySize(
            tenMinutes: rate.formattedSessionSize(duration: 10 * 60),
            hour: rate.formattedSessionSize(duration: 60 * 60)
        )
    }

    private func prefsCheckRow(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { _ in action() }))
            .toggleStyle(.checkbox)
    }

    private func prefsTextButton(_ title: String, action: @escaping () -> Void) -> some View {
        Text(title)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            )
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
    }

    private func revealRecordingsFolder() {
        let folder = preferences.recordingsDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}
