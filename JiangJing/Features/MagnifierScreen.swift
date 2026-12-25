import SwiftUI
import UIKit

@MainActor
struct MagnifierScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @StateObject private var model = CameraController(library: MediaLibraryModel())
    @State private var showHint = true
    @State private var showLibrary = false
    @State private var showPrivacy = false
    @State private var showSupport = false
    @State private var showPro = false
    @AppStorage(ProOffer.seenKey) private var proEntrySeen = false
    @State private var headerHeight: CGFloat = 0
    @State private var labelPhoto: FrozenPhoto?
    @State private var pendingShareID: UUID?

    var body: some View {
        ZStack {
            CraftColor.ink
            if model.authorization != .authorized {
                PermissionView(
                    denied: model.authorization != .notDetermined,
                    allow: { model.requestCameraAccess() },
                    openSettings: openSettings
                )
            } else if let problem = model.problem, !model.isRecording {
                ProblemView(problem: problem, retry: { model.restart() })
            } else {
                cameraStage
            }
        }
        .overlay(alignment: .topLeading) {
            // Top-aligned: at large text sizes the icons grow, and Pro must not sink onto the sound button.
            HStack(alignment: .top, spacing: 8) {
                headerButtons
                    .measured("header")
                if showsProEntry {
                    ProHeaderButton(compact: proEntrySeen) { showPro = true }
                        .measured("pro")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { headerHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { headerHeight = $0 }
            })
            .padding(.horizontal, 20)
        }
        .sheet(isPresented: $showPro) {
            ProPaywallView { showPro = false }
        }
        .sheet(isPresented: $showLibrary) { MediaLibraryView(library: model.media) }
        .sheet(isPresented: $showPrivacy) { PrivacyPolicyView() }
        .sheet(isPresented: $showSupport) { SupportView() }
        .sheet(item: $labelPhoto, onDismiss: {
            // Share only after the editor sheet has really gone, so ShareCenter is not rejected mid-transition.
            if let id = pendingShareID {
                pendingShareID = nil
                model.media.share(id)
            }
        }) { photo in
            LabelEditorView(photo: photo, media: model.media) { id in
                pendingShareID = id
                labelPhoto = nil
            }
        }
        .alert(
            model.alert?.title ?? "",
            isPresented: alertPresented,
            actions: {
                Button(L10n.actionClose, role: .cancel) {}
            },
            message: {
                Text(model.alert?.message ?? "")
            }
        )
        .onReceive(model.media.$storageError) { failed in
            if failed && !showLibrary {
                model.alert = AppAlert(title: L10n.storageTitle, message: L10n.storageBody)
                model.media.storageError = false
            }
        }
        .onReceive(model.media.$shareError) { failed in
            if failed && !showLibrary {
                model.alert = AppAlert(title: L10n.shareFailedTitle, message: L10n.shareFailedBody)
                model.media.shareError = false
            }
        }
        .onChange(of: model.media.records) { records in
            if let photo = model.frozenPhoto, !records.contains(where: { $0.id == photo.id }) { model.dismissFreeze() }
            if let clip = model.recordedClip, !records.contains(where: { $0.id == clip.id }) { model.dismissClip() }
        }
        .onAppear {
            model.onForeground()
            scheduleHintDismissal()
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                model.onForeground()
            case .background:
                model.onBackground()
            case .inactive:
                model.onInactive()
            @unknown default:
                model.onInactive()
            }
        }
    }

    private var headerButtons: some View {
        HStack {
            Button { showLibrary = true } label: {
                Label(L10n.mediaTitle, systemImage: "photo.on.rectangle")
            }
            Button { showPrivacy = true } label: {
                Label(L10n.privacyTitle, systemImage: "hand.raised")
            }
            Button { showSupport = true } label: {
                Label(L10n.supportTitle, systemImage: "heart")
            }
            .accessibilityLabel(L10n.a11ySupport)
        }
        .labelStyle(.iconOnly)
        .font(.title2)
        .padding(12)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var showsProEntry: Bool {
        model.authorization == .authorized && model.problem == nil && ProOffer.isVisibleOnCamera(
            isReady: model.isReady, isRecording: model.isRecording,
            isCapturing: model.isCapturingPhoto, hasFrozenPhoto: model.frozenPhoto != nil
        )
    }

    private var alertPresented: Binding<Bool> {
        Binding(
            get: { model.alert != nil },
            set: { presented in
                if !presented { model.alert = nil }
            }
        )
    }

    private var cameraStage: some View {
        ZStack {
            CameraPreviewView(
                session: model.session,
                focusPoint: model.focusPoint,
                onPinch: { recognizer in
                    showHint = false
                    model.handlePinch(recognizer)
                },
                onTap: { point in
                    showHint = false
                    model.focus(at: point)
                },
                onDoubleTap: {
                    showHint = false
                    Haptics.tap()
                    model.resetZoom()
                },
                onLayout: { model.updatePreviewSize($0) },
                onLayerReady: { model.attachPreviewLayer($0) }
            )
            .ignoresSafeArea()

            #if DEBUG
            if let picture = model.screenshotPicture {
                FullScreenImage(image: picture)
                    .allowsHitTesting(false)
            }
            #endif

            if let photo = model.frozenPhoto {
                FullScreenImage(image: photo.image)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.freezeHint)
                    .accessibilityAddTraits(.isImage)
            }

            LinearGradient(
                colors: [.black.opacity(0.55), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 180)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .allowsHitTesting(false)

            LinearGradient(
                colors: [.clear, .black.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 340)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)

            if model.isRecording {
                Rectangle()
                    .strokeBorder(Color.red.opacity(0.9), lineWidth: 4)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            VStack(spacing: 12) {
                topBar
                if showHint, model.frozenPhoto == nil, !model.isRecording {
                    Text(L10n.hintGestures)
                        .font(.system(.subheadline, design: .rounded).weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.45), in: Capsule())
                        .transition(.opacity)
                }
                Spacer()
                ViewThatFits(in: .vertical) {
                    captureControls.fixedSize(horizontal: false, vertical: true)
                    ScrollView { captureControls }
                }
                .measured("controls")
            }
            .padding(.horizontal, 20)
            // Below the header row, which grows with the text size.
            .padding(.top, max(64, headerHeight + 8))
            .padding(.bottom, 8)

            if !model.isReady && !model.isRecording {
                startingOverlay
                    .ignoresSafeArea()
            }
        }
    }

    private var captureControls: some View {
        VStack(spacing: 12) {
            if model.frozenPhoto == nil, let clip = model.recordedClip {
                ClipBanner(
                    clip: clip,
                    library: model.media,
                    onShare: { model.media.share(clip.id) },
                    onClose: { model.dismissClip() },
                    onSettings: openSettings
                )
            }
            if let photo = model.frozenPhoto {
                FreezeOverlay(
                    photo: photo,
                    library: model.media,
                    onShare: { model.media.share(photo.id) },
                    onContinue: { model.dismissFreeze() },
                    onSettings: openSettings,
                    onLabel: { labelPhoto = photo }
                )
            } else {
                ControlBar(model: model)
            }
        }
    }

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ZoomScale.format(model.zoomFactor))
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .accessibilityLabel(L10n.a11yZoom)
                        .accessibilityValue(ZoomScale.format(model.zoomFactor))
                        .measured("zoom")
                    if model.usesCloseUpCamera {
                        Text(L10n.badgeCloseUp)
                            .font(.system(.caption, design: .rounded).weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(CraftColor.amber, in: Capsule())
                    }
                }
                Spacer()
                audioButton
                    .measured("sound")
            }
            if model.isRecording, let started = model.recordingStartedAt {
                RecordingClock(startedAt: started)
            }
        }
    }

    private var audioButton: some View {
        Button {
            Haptics.tap()
            model.setAudioEnabled(!model.audioEnabled)
        } label: {
            ZStack {
                Circle()
                    .fill(model.audioEnabled ? CraftColor.amber : Color.white.opacity(0.16))
                if model.isConfiguringAudio {
                    ProgressView()
                        .tint(model.audioEnabled ? .black : .white)
                } else {
                    Image(systemName: model.audioEnabled ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(model.audioEnabled ? Color.black : Color.white)
                }
            }
            .frame(width: 56, height: 56)
        }
        .buttonStyle(.plain)
        .disabled(model.isRecording || model.isConfiguringAudio)
        .accessibilityLabel(model.audioEnabled ? L10n.a11yAudioOn : L10n.a11yAudioOff)
        .accessibilityHint(L10n.actionAudio)
    }

    private var startingOverlay: some View {
        ZStack {
            Color.black.opacity(0.35)
            VStack(spacing: 16) {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.2)
                Text(L10n.cameraStarting)
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(.white)
            }
        }
        .allowsHitTesting(true)
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }

    private func scheduleHintDismissal() {
        DispatchQueue.main.asyncAfter(deadline: .now() + MagnifierConfig.hintVisibleDuration) {
            withAnimation(.easeOut(duration: 0.3)) {
                showHint = false
            }
        }
    }
}

#if DEBUG
extension MagnifierScreen {
    /// UI screenshots only: shows the real screen for a prepared model.
    init(screenshotModel: CameraController) {
        _model = StateObject(wrappedValue: screenshotModel)
    }
}

/// Where the camera controls ended up on screen, for the layout test.
struct ControlFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}
#endif

private extension View {
    /// Reports the frame to `ControlFrames` in DEBUG; does nothing in a release build.
    @ViewBuilder func measured(_ name: String) -> some View {
        #if DEBUG
        background(GeometryReader { proxy in
            Color.clear.preference(key: ControlFrames.self, value: [name: proxy.frame(in: .global)])
        })
        #else
        self
        #endif
    }
}

/// Fills the whole screen without taking part in layout. An image that is itself scaled to fill reports its
/// full-screen height, which stretches the stage past the safe area and pushes the top row into the status bar.
private struct FullScreenImage: View {
    let image: UIImage

    var body: some View {
        Color.clear
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
            .ignoresSafeArea()
    }
}

private struct RecordingClock: View {
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
            let elapsed = ClockFormat.string(from: context.date.timeIntervalSince(startedAt))
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 10, height: 10)
                Text(elapsed)
                    .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.black.opacity(0.55), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.actionRecord)
            .accessibilityValue(elapsed)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

private struct PermissionView: View {
    let denied: Bool
    let allow: () -> Void
    let openSettings: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 72, weight: .regular))
                    .foregroundStyle(CraftColor.amber)
                    .padding(.top, 48)
                Text(denied ? L10n.permDeniedTitle : L10n.permTitle)
                    .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(denied ? L10n.permDeniedBody : L10n.permBody)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if denied {
                    Button(L10n.permSettings, action: openSettings)
                        .buttonStyle(CraftButtonStyle())
                } else {
                    Button(L10n.permAllow, action: allow)
                        .buttonStyle(CraftButtonStyle())
                }
            }
            .padding(28)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct ProblemView: View {
    let problem: CameraProblem
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "camera.fill")
                .font(.system(size: 56))
                .foregroundStyle(CraftColor.amber)
            Text(problem == .noCamera ? L10n.cameraNoneTitle : L10n.cameraStalledTitle)
                .font(.system(.title, design: .rounded).weight(.semibold))
                .multilineTextAlignment(.center)
            Text(problem == .noCamera ? L10n.cameraNoneBody : L10n.cameraStalledBody)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if problem == .noPreview {
                Button(L10n.cameraRetry, action: retry)
                    .buttonStyle(CraftButtonStyle())
            }
        }
        .padding(28)
        .frame(maxWidth: 520)
    }
}
