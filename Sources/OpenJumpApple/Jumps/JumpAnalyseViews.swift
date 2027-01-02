#if os(iOS)
import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import OpenJumpCore

extension JumpHomeView {
    /// Full-screen video-dominant frame selector matching Android `23_demo_cmj_selector`:
    /// floating dark pills (back, protocol/fps, zoom, options), floating bottom transport,
    /// custom sports timeline with event markers, equal-width event status cards, and a
    /// single pinned pill CTA (Mark / Calculate / Review result).
    var analyseScreen: some View {
        VStack(spacing: 0) {
            if state.activeTestingContext != nil {
                activeTestingBanner
                    .padding(.horizontal, OpenJumpSpacing.md)
                    .padding(.vertical, OpenJumpSpacing.xs)
                    .background(theme.background)
            }
            if let manifest = workflow.manifest, let video = workflow.video {
                GeometryReader { geo in
                    let isWideSplit = geo.size.width >= 760 && geo.size.width > geo.size.height
                    if isWideSplit {
                        HStack(spacing: 0) {
                            VStack(spacing: 0) {
                                analyseVideoStage(manifest: manifest, video: video)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                sportsTimeline(manifest: manifest)
                                    .padding(.horizontal, OpenJumpSpacing.md)
                                    .padding(.vertical, OpenJumpSpacing.sm)
                                    .background(Color.black)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                            Divider()
                                .overlay(theme.outlineVariant.opacity(0.35))

                            ScrollView {
                                analyseControlsPanel()
                                    .padding(.horizontal, OpenJumpSpacing.lg)
                                    .padding(.vertical, OpenJumpSpacing.md)
                            }
                            .frame(width: min(max(geo.size.width * 0.34, 300), 380))
                            .frame(maxHeight: .infinity)
                            .background(theme.background)
                        }
                    } else {
                        VStack(spacing: 0) {
                            analyseVideoStage(manifest: manifest, video: video)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)

                            sportsTimeline(manifest: manifest)
                                .padding(.horizontal, OpenJumpSpacing.md)
                                .padding(.vertical, OpenJumpSpacing.sm)
                                .background(Color.black)

                            analyseControlsPanel()
                                .padding(.horizontal, OpenJumpSpacing.lg)
                                .padding(.top, OpenJumpSpacing.sm)
                                .padding(.bottom, OpenJumpSpacing.md)
                                .background(theme.background)
                        }
                    }
                }
            } else {
                Spacer()
                ProgressView(AppText.string("jumps.video.waiting", language: language))
                    .foregroundStyle(theme.onSurface)
                Spacer()
            }
        }
        .background(theme.background.ignoresSafeArea())
        .foregroundStyle(theme.onSurface)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            isJumpsVisible = true
            if workflow.events.isEmpty,
               let sel = workflow.selectedEvent,
               workflow.optionalEvents.contains(sel),
               let firstReq = workflow.requiredEvents.first {
                workflow.selectEvent(firstReq)
            }
            // The destination owns the viewer. NavigationStack can publish
            // intermediate paths during a push inside a full-screen cover.
            if scenePhase != .background { workflow.viewerAppeared() }
        }
        .onDisappear {
            stageUI.analyseIsPinching = false
            stageUI.analyseDidPinch = false
            stageUI.analyseIsDragging = false
            workflow.viewerDisappeared()
        }
        .sheet(isPresented: $stageUI.showAnalyseToolsSheet) {
            NavigationStack {
                ScrollView {
                    analysisToolsPanel()
                        .padding(OpenJumpSpacing.lg)
                        .foregroundStyle(theme.onSurface)
                }
                .background(theme.background.ignoresSafeArea())
                .openJumpNavigationBar(title: AppText.string("jumps.selector.tools", language: language))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppText.string("common.close", language: language)) { stageUI.showAnalyseToolsSheet = false }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(AppText.string("common.cancel", language: language), role: .destructive) {
                            stageUI.showAnalyseToolsSheet = false
                            cancelFlow()
                        }
                        .foregroundStyle(.red)
                    }
                }
            }
            .sheet(isPresented: $showPreflightReport) {
                if let manifest = workflow.manifest {
                    VideoPreflightSheet(
                        report: VideoPreflightFactory.report(manifest: manifest, profile: .jump),
                        language: language,
                        locale: locale
                    )
                }
            }
            .onDisappear { showPreflightReport = false }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private func analyseControlsPanel() -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            if workflow.isDemo {
                Label(AppText.string("home.demo.title", language: language), systemImage: "play.rectangle")
                    .font(.caption.bold())
                    .foregroundStyle(theme.primary)
            }
            eventStatusCardsRow

            if workflow.isCalculating {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("jumps.calculate.loading")
            }
            if workflow.savedMeasurement == nil, let errorKey = workflow.errorKey {
                Text(AppText.string(errorKey, language: language))
                    .font(.caption).foregroundStyle(.red)
                    .lineLimit(2)
            }
            if workflow.isPlaybackFailed {
                Button {
                    workflow.retryPlaybackAttachment()
                } label: {
                    Label(AppText.string("jumps.playback.retry", language: language), systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("jumps.playback.retry")
            }

            if let hint = bottomHint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("jumps.action.hint")
            }

            if needsMarkAction {
                OpenJumpPrimaryButton(
                    title: compactMarkButtonTitle,
                    systemImage: "mappin.and.ellipse",
                    disabled: !workflow.canMarkDisplayedFrame || !workflow.selectedFrameInOrder || workflow.isCalculating
                ) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    workflow.markSelectedEvent()
                }
                .accessibilityIdentifier("jumps.event.mark")
            } else if workflow.metrics != nil {
                OpenJumpPrimaryButton(
                    title: AppText.string("jumps.flow.reviewResult", language: language),
                    systemImage: "chart.bar",
                    disabled: workflow.isSaving || workflow.isCalculating
                ) {
                    pushRoute(.result)
                }
                .accessibilityIdentifier("jumps.flow.reviewResult")
            } else {
                OpenJumpPrimaryButton(
                    title: AppText.string("jumps.results.calculate", language: language),
                    systemImage: "function",
                    disabled: !workflow.canCalculate(for: state) || workflow.isBusy
                ) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    workflow.calculate(using: state) {
                        // Auto-advance ONLY while the Jumps root is
                        // appeared, the scene is active, and Analyse
                        // is still the visible route with metrics in
                        // hand. A calculation finishing after the user
                        // went Back never stacks `.result` over the
                        // catalog/camera; the Review result CTA on
                        // Analyse surfaces it instead.
                        guard JumpWorkflowPresentation.shouldAutoAdvanceToResult(
                            isVisible: isJumpsVisible,
                            isActiveScene: scenePhase == .active,
                            visibleRoute: visibleRoute,
                            resultAvailable: workflow.metrics != nil
                        ) else { return }
                        stageUI.resultTab = 0
                        pushRoute(.result)
                    }
                }
                .accessibilityIdentifier("jumps.calculate")
            }
        }
    }

    private func analyseFittedRect(
        stageSize: CGSize,
        manifest: JumpVideoManifest
    ) -> (x: Double, y: Double, width: Double, height: Double) {
        if manifest.presentationWidth > 0, manifest.presentationHeight > 0,
           let geometry = try? VideoPresentationGeometry(
               width: manifest.presentationWidth,
               height: manifest.presentationHeight
           ) {
            return AngleViewportTransform.fittedRect(
                image: geometry,
                canvasWidth: Double(stageSize.width),
                canvasHeight: Double(stageSize.height)
            )
        }
        return (0, 0, Double(stageSize.width), Double(stageSize.height))
    }

    private func clampAnalysePan(
        _ proposed: CGSize,
        zoom: CGFloat,
        stageSize: CGSize,
        manifest: JumpVideoManifest
    ) -> CGSize {
        guard zoom > 1.01, stageSize.width > 0, stageSize.height > 0 else { return .zero }
        let fitted = analyseFittedRect(stageSize: stageSize, manifest: manifest)
        let clamped = AngleViewportTransform.clampedPan(
            panX: Double(proposed.width),
            panY: Double(proposed.height),
            fitted: fitted,
            zoom: Double(zoom)
        )
        return CGSize(width: clamped.x, height: clamped.y)
    }

    func analyseVideoStage(manifest: JumpVideoManifest, video: ImportedJumpVideo) -> some View {
        let isDisplayed = isFrameDisplayed(manifest: manifest, video: video)
        let liveIndex = workflow.nativePreviewIndex ?? workflow.frameIndex
        let fps = manifest.detectedFps
        let ptsUs = manifest.frames.indices.contains(liveIndex) ? manifest.frames[liveIndex].ptsUs : 0

        return GeometryReader { proxy in
            ZStack {
                Color.black

                // Zoomable / pannable video surface
                Group {
                    if workflow.showsNativePreview, let preview = workflow.previewPlayer {
                        NativePlayerLayer(player: preview)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("jumps.preview.native")
                    } else if let frame = workflow.presentedFrame, isDisplayed {
                        Image(uiImage: UIImage(cgImage: frame.image))
                            .resizable()
                            .scaledToFit()
                            .accessibilityIdentifier("jumps.frame.image")
                    } else if let preview = workflow.scrubPreviewFrame, preview.sourceID == video.id {
                        Image(uiImage: UIImage(cgImage: preview.image))
                            .resizable()
                            .scaledToFit()
                            .accessibilityIdentifier("jumps.frame.scrubPreview")
                    } else if workflow.isFrameLoading, let previous = lastRenderedFrame, previous.sourceID == video.id {
                        Image(uiImage: UIImage(cgImage: previous.image))
                            .resizable()
                            .scaledToFit()
                    } else {
                        VStack(spacing: OpenJumpSpacing.sm) {
                            if workflow.isFrameLoading {
                                ProgressView(AppText.string("jumps.video.frameLoading", language: language))
                                    .tint(.white)
                                    .foregroundStyle(.white)
                            } else if workflow.errorKey == "jumps.error.frame" {
                                Text(AppText.string("jumps.error.frame", language: language))
                                    .font(.callout).foregroundStyle(.white)
                                Button(AppText.string("jumps.video.retry", language: language)) {
                                    workflow.requestFrame(workflow.frameIndex)
                                }
                                .buttonStyle(.bordered).tint(.white)
                            } else {
                                Text(AppText.string("jumps.video.waiting", language: language))
                                    .font(.callout).foregroundStyle(.white)
                            }
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .scaleEffect(stageUI.analyseZoom)
                .offset(stageUI.analysePan)
                .clipped()
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            guard !stageUI.analyseIsPinching, !stageUI.analyseDidPinch, stageUI.analyseZoom > 1.01 else { return }
                            stageUI.analyseIsDragging = true
                            stageUI.analysePan = clampAnalysePan(
                                CGSize(
                                    width: stageUI.analyseLastPan.width + value.translation.width,
                                    height: stageUI.analyseLastPan.height + value.translation.height
                                ),
                                zoom: stageUI.analyseZoom,
                                stageSize: proxy.size,
                                manifest: manifest
                            )
                        }
                        .onEnded { _ in
                            let wasPinch = stageUI.analyseDidPinch
                            stageUI.analyseIsDragging = false
                            if !stageUI.analyseIsPinching {
                                stageUI.analyseDidPinch = false
                            }
                            if wasPinch {
                                stageUI.analysePan = clampAnalysePan(
                                    stageUI.analysePan,
                                    zoom: stageUI.analyseZoom,
                                    stageSize: proxy.size,
                                    manifest: manifest
                                )
                                stageUI.analyseLastPan = stageUI.analysePan
                                return
                            }
                            if stageUI.analyseZoom <= 1.01 {
                                stageUI.analysePan = .zero
                                stageUI.analyseLastPan = .zero
                            } else {
                                stageUI.analysePan = clampAnalysePan(
                                    stageUI.analysePan,
                                    zoom: stageUI.analyseZoom,
                                    stageSize: proxy.size,
                                    manifest: manifest
                                )
                                stageUI.analyseLastPan = stageUI.analysePan
                            }
                        }
                )

                // Top floating pills bar
                VStack {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        Button {
                            cancelFlow()
                        } label: {
                            Image(systemName: "chevron.backward")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .background(.black.opacity(0.66), in: Circle())
                                .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                        }
                        .disabled(workflow.isSaving)
                        .accessibilityLabel(AppText.string("common.back", language: language))
                        .accessibilityIdentifier("jumps.analyse.back")

                        Text(verbatim: fps != nil && fps! > 0 ? "\(shortProtocolLabel(for: workflow.setup.protocolKey)) · \(fps!) fps" : shortProtocolLabel(for: workflow.setup.protocolKey))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, OpenJumpSpacing.md)
                            .frame(minHeight: 40)
                            .background(.black.opacity(0.66), in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                            .accessibilityIdentifier("jumps.analyse.fpsBadge")

                        Spacer(minLength: 4)

                        // Zoom pill (- | 1x | + | reset)
                        HStack(spacing: 4) {
                            Button {
                                stageUI.analyseZoom = max(1.0, (stageUI.analyseZoom - 0.5))
                                stageUI.analyseLastZoom = stageUI.analyseZoom
                                stageUI.analysePan = clampAnalysePan(
                                    stageUI.analysePan,
                                    zoom: stageUI.analyseZoom,
                                    stageSize: proxy.size,
                                    manifest: manifest
                                )
                                stageUI.analyseLastPan = stageUI.analysePan
                            } label: {
                                Image(systemName: "minus")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 28, height: 36)
                            }
                            Text(verbatim: stageUI.analyseZoom == 1.0 ? "1×" : String(format: "%.1f×", locale: locale, Double(stageUI.analyseZoom)))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .frame(minWidth: 28)
                            Button {
                                stageUI.analyseZoom = min(6.0, (stageUI.analyseZoom + 0.5))
                                stageUI.analyseLastZoom = stageUI.analyseZoom
                                stageUI.analysePan = clampAnalysePan(
                                    stageUI.analysePan,
                                    zoom: stageUI.analyseZoom,
                                    stageSize: proxy.size,
                                    manifest: manifest
                                )
                                stageUI.analyseLastPan = stageUI.analysePan
                            } label: {
                                Image(systemName: "plus")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 28, height: 36)
                            }
                            if stageUI.analyseZoom > 1.0 {
                                Button {
                                    stageUI.analyseZoom = 1.0; stageUI.analyseLastZoom = 1.0
                                    stageUI.analysePan = .zero; stageUI.analyseLastPan = .zero
                                } label: {
                                    Image(systemName: "arrow.counterclockwise")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 28, height: 36)
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                        .background(.black.opacity(0.66), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))

                        Button {
                            stageUI.showAnalyseToolsSheet = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .background(.black.opacity(0.66), in: Circle())
                                .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                        }
                        .accessibilityLabel(AppText.string("jumps.selector.tools", language: language))
                        .accessibilityIdentifier("jumps.analyse.tools")
                    }
                    .padding(.horizontal, OpenJumpSpacing.md)
                    .padding(.top, OpenJumpSpacing.sm)

                    Spacer()

                    // Bottom floating transport + timestamp pill
                    VStack(spacing: OpenJumpSpacing.xs) {
                        FrameTransport(
                            language: language, prefix: "jumps",
                            canGoBack: canStepBackward(manifest: manifest),
                            canGoForward: canStepForward(manifest: manifest),
                            canPlay: workflow.canTogglePlayback, playing: showsPauseIntent,
                            step: {
                                UISelectionFeedbackGenerator().selectionChanged()
                                workflow.stepFrameForAccessibility(by: $0)
                            },
                            toggle: { workflow.togglePlayback() }
                        )

                        Text(verbatim: "\(compactTime(ptsUs)) s · \(liveIndex + 1)/\(manifest.frames.count)\(workflow.playbackRate != 1.0 ? " · \(PlaybackSpeed.label(workflow.playbackRate, locale: locale))" : "")")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.68), in: Capsule())
                            .accessibilityIdentifier("jumps.frame.index")
                    }
                    .padding(.bottom, OpenJumpSpacing.sm)
                }
            }
            .focalPinch(
                onBegan: { _ in
                    if stageUI.analyseIsDragging {
                        stageUI.analysePan = stageUI.analyseLastPan
                    }
                    stageUI.analyseIsPinching = true
                    stageUI.analyseDidPinch = true
                    stageUI.analyseLastZoom = stageUI.analyseZoom
                    stageUI.analyseLastPan = stageUI.analysePan
                },
                onChanged: { pinch in
                    let fitted = analyseFittedRect(stageSize: proxy.size, manifest: manifest)
                    let result = AngleViewportTransform.anchoredPinch(
                        startZoom: Double(stageUI.analyseLastZoom),
                        proposedZoom: Double(stageUI.analyseLastZoom * pinch.scale),
                        startPanX: Double(stageUI.analyseLastPan.width),
                        startPanY: Double(stageUI.analyseLastPan.height),
                        startFocalX: Double(pinch.startLocation.x),
                        startFocalY: Double(pinch.startLocation.y),
                        currentFocalX: Double(pinch.currentLocation.x),
                        currentFocalY: Double(pinch.currentLocation.y),
                        fitted: fitted,
                        maxZoom: 6.0
                    )
                    stageUI.analyseZoom = CGFloat(result.zoom)
                    stageUI.analysePan = CGSize(width: result.panX, height: result.panY)
                },
                onEnded: { _ in
                    stageUI.analyseIsPinching = false
                    if !stageUI.analyseIsDragging {
                        stageUI.analyseDidPinch = false
                    }
                    if stageUI.analyseZoom <= 1.01 {
                        stageUI.analyseZoom = 1.0
                        stageUI.analyseLastZoom = 1.0
                        stageUI.analysePan = .zero
                        stageUI.analyseLastPan = .zero
                    } else {
                        stageUI.analyseLastZoom = stageUI.analyseZoom
                        stageUI.analysePan = clampAnalysePan(
                            stageUI.analysePan,
                            zoom: stageUI.analyseZoom,
                            stageSize: proxy.size,
                            manifest: manifest
                        )
                        stageUI.analyseLastPan = stageUI.analysePan
                    }
                }
            )
        }
    }

    func sportsTimeline(manifest: JumpVideoManifest) -> some View {
        let count = max(1, manifest.frames.count)
        let currentIndex = workflow.nativePreviewIndex ?? workflow.scrubRequestedIndex
        let frameTimes = manifest.frames.map(\.ptsUs)
        let showFineToggle = TimelineFineWindow.isUseful(frameTimesUs: frameTimes) && !workflow.isTransportPlaying
        let activeWindow: TimelineFineWindow? = {
            guard !workflow.isTransportPlaying, let window = stageUI.analyseFineWindow else { return nil }
            if window.contains(index: currentIndex) {
                return window
            }
            return TimelineFineWindow.centered(frameTimesUs: frameTimes, aroundIndex: currentIndex)
        }()
        let fraction: CGFloat = {
            if let activeWindow {
                return CGFloat(activeWindow.fraction(forIndex: currentIndex))
            }
            return count > 1 ? CGFloat(currentIndex) / CGFloat(count - 1) : 0
        }()
        let visibleEvents: [JumpEventMark] = {
            guard let activeWindow else { return workflow.events }
            return workflow.events.filter { activeWindow.contains(index: $0.frameIndex) }
        }()

        return VStack(spacing: 4) {
            if showFineToggle {
                HStack(spacing: OpenJumpSpacing.xs) {
                    if let activeWindow {
                        Text(verbatim: "\(compactTime(activeWindow.startPtsUs)) s — \(compactTime(activeWindow.endPtsUs)) s")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(theme.primary)
                    }
                    Spacer()
                    Button {
                        if stageUI.analyseFineWindow != nil {
                            stageUI.analyseFineWindow = nil
                        } else {
                            stageUI.analyseFineWindow = TimelineFineWindow.centered(
                                frameTimesUs: frameTimes,
                                aroundIndex: currentIndex
                            )
                        }
                    } label: {
                        Label(
                            AppText.string(
                                stageUI.analyseFineWindow == nil ? "jumps.timeline.fineScrub" : "jumps.timeline.fullVideo",
                                language: language
                            ),
                            systemImage: stageUI.analyseFineWindow == nil ? "plus.magnifyingglass" : "minus.magnifyingglass"
                        )
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(stageUI.analyseFineWindow == nil ? theme.onSurfaceVariant : theme.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            stageUI.analyseFineWindow == nil ? theme.surfaceContainerHigh.opacity(0.65) : theme.primaryContainer.opacity(0.55),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("jumps.timeline.fineToggle")
                }
            }

            GeometryReader { proxy in
                let w = max(proxy.size.width, 1)
                let h = proxy.size.height
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(white: 0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(
                                    activeWindow != nil ? theme.primary.opacity(0.75) : .white.opacity(0.16),
                                    lineWidth: activeWindow != nil ? 1.5 : 1
                                )
                        )

                    // Tick marks
                    Canvas { context, size in
                        let ticks = min(max(12, count / 4), 36)
                        for i in 1..<ticks {
                            let x = size.width * CGFloat(i) / CGFloat(ticks)
                            let tall = i % 4 == 0
                            let rect = CGRect(x: x - 0.5, y: tall ? size.height * 0.25 : size.height * 0.36,
                                              width: 1, height: tall ? size.height * 0.50 : size.height * 0.28)
                            context.fill(Path(rect), with: .color(.white.opacity(tall ? 0.35 : 0.18)))
                        }
                    }

                    // Event markers on timeline
                    ForEach(visibleEvents, id: \.kind) { mark in
                        let mf: CGFloat = {
                            if let activeWindow {
                                return CGFloat(activeWindow.fraction(forIndex: mark.frameIndex))
                            }
                            return count > 1 ? CGFloat(mark.frameIndex) / CGFloat(count - 1) : 0
                        }()
                        Rectangle()
                            .fill(mark.kind == .takeoff ? theme.primary : theme.warning)
                            .frame(width: 5, height: h - 4)
                            .offset(x: min(max(mf * w - 2.5, 0), w - 5))
                    }

                    // Playhead indicator
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.white)
                        .frame(width: 3, height: h + 6)
                        .offset(x: min(max(fraction * w - 1.5, 0), w - 3))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !workflow.isScrubbing { workflow.beginScrubbing() }
                            let f = min(max(Double(value.location.x / w), 0), 1)
                            let target: Int
                            if let activeWindow {
                                target = activeWindow.index(forFraction: f)
                            } else {
                                target = Int((CGFloat(f) * CGFloat(max(0, count - 1))).rounded())
                            }
                            workflow.updateScrubTarget(target)
                        }
                        .onEnded { _ in
                            workflow.endScrubbing()
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AppText.string("jumps.playback.scrub", language: language))
                .accessibilityValue(sliderValue(manifest: manifest))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: workflow.stepFrameForAccessibility(by: 1)
                    case .decrement: workflow.stepFrameForAccessibility(by: -1)
                    @unknown default: break
                    }
                }
                .accessibilityIdentifier("jumps.frame.slider")
            }
            .frame(height: 36)
        }
        .onChange(of: workflow.isTransportPlaying) { playing in
            if playing { stageUI.analyseFineWindow = nil }
        }
    }

    var eventStatusCardsRow: some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            ForEach(workflow.requiredEvents, id: \.self) { kind in
                let mark = workflow.event(for: kind)
                let isSelected = workflow.selectedEvent == kind
                let isNextUnmarked = mark == nil && workflow.nextEventToMark == kind
                let compact = workflow.requiredEvents.count > 2
                HStack(spacing: 0) {
                    Button {
                        workflow.reviewEvent(kind)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AppText.string(eventTitleKey(kind), language: language))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(theme.onSurface)
                                .minimumScaleFactor(0.78)
                                .lineLimit(compact ? 2 : 1)
                            if let mark {
                                Text(verbatim: "F\(mark.frameIndex + 1)" + (compact ? "" : " · \(compactTime(mark.ptsUs)) s"))
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(theme.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            } else {
                                Text(AppText.string(isNextUnmarked ? "jumps.selector.nextToMark" : "jumps.selector.pending", language: language))
                                    .font(.caption.weight(isNextUnmarked ? .semibold : .regular))
                                    .foregroundStyle(isNextUnmarked ? theme.primary : theme.onSurfaceVariant)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                        }
                        .padding(.leading, compact ? 8 : OpenJumpSpacing.md)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier(eventIdentifier(kind))
                    if mark != nil && workflow.savedMeasurement == nil {
                        Button {
                            workflow.clearEvent(kind)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.body)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .frame(width: compact ? 34 : 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(clearEventLine(kind: kind))
                        .accessibilityIdentifier("jumps.clear." + kind.rawValue)
                    }
                }
                .buttonStyle(.plain)
                .disabled(workflow.savedMeasurement != nil || workflow.isSaving)
                .frame(maxWidth: .infinity)
                .background(
                    isSelected ? theme.primaryContainer.opacity(colorScheme == .dark ? 0.45 : 0.32) : theme.surfaceContainerLow,
                    in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                        .stroke(isSelected ? theme.primary : theme.outlineVariant.opacity(0.45), lineWidth: isSelected ? 1.5 : 1)
                )
            }
        }
    }


    /// Marks/timing/notes sidebar (P2c). Single definition rendered once in
    /// either layout branch; results stay outside and full width below.
    func analysisToolsPanel() -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if workflow.setup.protocolKey == .dropJump && workflow.isDropHeightMissingOrInvalid && workflow.savedMeasurement == nil {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                        Label(
                            AppText.string("jumps.dropHeight.missingBanner", language: language),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.error)
                        HStack {
                            Text(AppText.string("jumps.setup.dropHeight", language: language))
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                            Spacer()
                            TextField(
                                "",
                                text: Binding(
                                    get: { workflow.setup.dropHeightInput },
                                    set: { workflow.updateDropHeightDuringAnalysis($0, app: state) }
                                ),
                                prompt: Text(workflow.dropHeightUnit).foregroundColor(theme.onSurfaceVariant)
                            )
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(theme.onSurface)
                            .tint(theme.primary)
                            .frame(width: 88, height: 34)
                            .padding(.horizontal, 8)
                            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(theme.error, lineWidth: 1.2)
                            )
                            .accessibilityIdentifier("jumps.analyse.dropHeight")
                            Text(verbatim: workflow.dropHeightUnit)
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                    }
                }
            }
            if workflow.manifest?.temporalContinuity?.hasGaps == true {
                Label(
                    AppText.string("jumps.video.gapsWarning", language: language),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(theme.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("jumps.analyse.gapsWarning")
            }
            if let manifest = workflow.manifest {
                let report = VideoPreflightFactory.report(manifest: manifest, profile: .jump)
                let statusColor: Color = {
                    switch report.status {
                    case .clean: return theme.positive
                    case .checks: return theme.warning
                    case .blocked: return theme.error
                    }
                }()
                let statusIcon: String = {
                    switch report.status {
                    case .clean: return "checkmark.shield.fill"
                    case .checks: return "exclamationmark.triangle.fill"
                    case .blocked: return "exclamationmark.octagon.fill"
                    }
                }()
                let statusKey: String = {
                    switch report.status {
                    case .clean: return "preflight.status.clean"
                    case .checks: return "preflight.status.checks"
                    case .blocked: return "preflight.status.blocked"
                    }
                }()
                let frameText = String(
                    format: AppText.string("preflight.detail.frames", language: language),
                    locale: locale,
                    arguments: [report.frameCount]
                )
                let summaryText: String = "\(report.resolutionText) · \(String(format: "%.1f", locale: locale, arguments: [report.medianFps])) \(AppText.string("preflight.unit.fps", language: language)) · \(frameText)"
                let statusText = AppText.string(statusKey, language: language)
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: statusIcon)
                                .foregroundStyle(statusColor)
                                .accessibilityHidden(true)
                            Text(AppText.string("preflight.title", language: language))
                                .font(.subheadline.weight(.semibold))
                            Spacer(minLength: 0)
                        }
                        Text(statusText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(statusColor)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(summaryText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(AppText.string("preflight.title", language: language))
                    .accessibilityValue("\(statusText), \(summaryText)")
                    .accessibilityIdentifier("jumps.analyse.preflightSummary")
                    Button {
                        showPreflightReport = true
                    } label: {
                        Label(AppText.string("preflight.open", language: language), systemImage: "list.bullet.rectangle")
                            .font(.caption.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("jumps.analyse.preflight")
                }
                .padding(OpenJumpSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12))
            }
            HStack(spacing: 8) {
                Text(AppText.string("playback.speed", language: language))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
                Spacer(minLength: 8)
                Picker(AppText.string("playback.speed", language: language), selection: Binding(
                    get: { workflow.playbackRate },
                    set: { workflow.setPlaybackRate($0) }
                )) {
                    ForEach(PlaybackSpeed.supportedRates, id: \.self) { rate in
                        Text(verbatim: PlaybackSpeed.label(rate, locale: locale)).tag(rate)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 190)
                .accessibilityIdentifier("jumps.playback.speed")
            }
            eventControls()
            timingPreviewPanel()
            TextField(
                "",
                text: Binding(
                    get: { workflow.notes },
                    set: { workflow.setNotes($0) }
                ),
                prompt: Text(AppText.string("jumps.results.notes", language: language))
                    .foregroundColor(theme.onSurfaceVariant),
                axis: .vertical
            )
            .lineLimit(3...5)
            .textFieldStyle(.plain)
            .foregroundStyle(theme.onSurface)
            .tint(theme.primary)
            .padding(OpenJumpSpacing.sm)
            .frame(minHeight: 48, alignment: .topLeading)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
            )
            .disabled(workflow.savedMeasurement != nil || workflow.isSaving)
            .accessibilityIdentifier("jumps.notes")

            timingDisclosure
        }
    }

    var timingDisclosure: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(AppText.string("jumps.timing.warning", language: language))
                Text(AppText.string("jumps.timing.slowMotion", language: language))
                Text(AppText.string("jumps.playback.sourceClock", language: language))
                    .accessibilityIdentifier("jumps.playback.sourceClock")
            }
            .font(.footnote)
            .foregroundStyle(theme.onSurfaceVariant)
            .fixedSize(horizontal: false, vertical: true)
        } label: {
            Label(AppText.string("common.moreInfo", language: language), systemImage: "info.circle")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
    }

    func canStepBackward(manifest: JumpVideoManifest) -> Bool {
        guard workflow.savedMeasurement == nil, !workflow.isSaving else { return false }
        return workflow.frameIndex > 0 || workflow.isTransportPlaying
    }

    func canStepForward(manifest: JumpVideoManifest) -> Bool {
        guard workflow.savedMeasurement == nil, !workflow.isSaving, !manifest.frames.isEmpty else { return false }
        return workflow.frameIndex < manifest.frames.count - 1 || workflow.isTransportPlaying
    }

    /// Pause affordance stays visible while playing or while a pending seek
    /// still holds playback intent (cancel available).
    var showsPauseIntent: Bool {
        workflow.isTransportPlaying || (workflow.playbackPhase == .seeking && workflow.playbackWantsPlayback)
    }

    func isFrameDisplayed(manifest: JumpVideoManifest, video: ImportedJumpVideo) -> Bool {
        guard let frame = workflow.presentedFrame,
              manifest.frames.indices.contains(workflow.frameIndex),
              manifest.sourceID == video.id else { return false }
        return frame.sourceID == video.id && frame.index == workflow.frameIndex && frame.ptsUs == manifest.frames[workflow.frameIndex].ptsUs
    }

    func sliderValue(manifest: JumpVideoManifest) -> String {
        String((workflow.nativePreviewIndex ?? workflow.scrubRequestedIndex) + 1) + " / " + String(manifest.frames.count)
    }

    var framePlaceholderLabel: String {
        if workflow.isFrameLoading {
            return AppText.string("jumps.video.frameLoading", language: language)
        } else if workflow.errorKey == "jumps.error.frame" {
            return AppText.string("jumps.error.frame", language: language)
        } else {
            return AppText.string("jumps.video.waiting", language: language)
        }
    }

    func eventControls() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AppText.string("jumps.help.marking", language: language)).font(.footnote).foregroundStyle(.secondary)
            ForEach(workflow.allOrderedEvents, id: \.self) { kind in
                let mark = workflow.event(for: kind)
                let isSelected = workflow.selectedEvent == kind
                VStack(alignment: .leading, spacing: 4) {
                    Button { workflow.selectEvent(kind) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? accentColor : Color.secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AppText.string(eventTitleKey(kind), language: language)).font(.body.weight(.medium))
                                if workflow.optionalEvents.contains(kind) {
                                    Text(AppText.string("jumps.event.movementStartOptional", language: language))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if let mark {
                                    Text(verbatim: eventMarkLine(mark: mark))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 4)
                            if mark != nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(workflow.savedMeasurement != nil || workflow.isSaving)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier(eventIdentifier(kind))
                    if mark != nil && workflow.savedMeasurement == nil {
                        Button {
                            workflow.clearEvent(kind)
                        } label: {
                            Text(verbatim: clearEventLine(kind: kind))
                                .frame(minHeight: 44)
                        }.buttonStyle(.borderless).disabled(workflow.isSaving)
                        .accessibilityIdentifier("jumps.event.clear")
                    }
                }
            }
            // Secondary re-mark: only once every required event is marked. The
            // anchored bottom bar owns the single primary Mark action, so this
            // keeps re-marking the selected exact frame without duplicating IDs.
            if allRequiredMarked, workflow.savedMeasurement == nil {
                Button {
                    workflow.markSelectedEvent()
                } label: {
                    Label(markButtonTitle, systemImage: "mappin.and.ellipse")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                .disabled(!workflow.canMarkDisplayedFrame || !workflow.selectedFrameInOrder)
                .accessibilityIdentifier("jumps.event.replace")
                .accessibilityLabel(AppText.string("jumps.action.replace", language: language) + ". " + markButtonTitle)
            }
            if !workflow.events.isEmpty && workflow.savedMeasurement == nil {
                Button(AppText.string("jumps.event.clear", language: language), role: .destructive) {
                    workflow.clearMarks()
                }.frame(minHeight: 48).disabled(workflow.isSaving)
                .accessibilityIdentifier("jumps.event.clear")
            }
        }
    }

    func eventIdentifier(_ kind: JumpEventKind) -> String {
        "jumps.event." + kind.rawValue
    }

    func eventMarkLine(mark: JumpEventMark) -> String {
        let frameWord = AppText.string("jumps.video.frame", language: language)
        return frameWord + " " + String(mark.frameIndex + 1) + " · " + formatPTS(mark.ptsUs) + " s"
    }

    func clearEventLine(kind: JumpEventKind) -> String {
        AppText.string("jumps.event.clear", language: language) + " · " + AppText.string(eventTitleKey(kind), language: language)
    }

    var compactMarkButtonTitle: String {
        guard let selected = workflow.selectedEvent else {
            return AppText.string("jumps.event.mark", language: language)
        }
        let template = AppText.string("jumps.selector.markEvent", language: language)
        let eventName = AppText.string(eventTitleKey(selected), language: language)
            .lowercased(with: locale)
        return template.replacingOccurrences(of: "%@", with: eventName)
    }

    var markButtonTitle: String {
        guard let selected = workflow.selectedEvent else {
            return AppText.string("jumps.event.mark", language: language)
        }
        let template = AppText.string("jumps.event.markSelected", language: language)
        let eventName = AppText.string(eventTitleKey(selected), language: language)
        let expanded = template.replacingOccurrences(of: "%@", with: eventName)
        if expanded == template {
            return AppText.string("jumps.event.mark", language: language) + " · " + eventName
        }
        return expanded
    }


    /// Every required event has a mark; the anchored bar then offers Calculate.
    var allRequiredMarked: Bool {
        !workflow.requiredEvents.isEmpty && workflow.nextEventToMark == nil
    }

    /// Re-enable marking when correcting a completed jump. Keep the old
    /// result intact until the user actually replaces a mark.
    var needsMarkAction: Bool {
        guard allRequiredMarked else { return true }
        guard workflow.savedMeasurement == nil, let kind = workflow.selectedEvent else { return false }
        return workflow.event(for: kind)?.frameIndex != workflow.frameIndex
    }

    var bottomHint: String? {
        guard workflow.savedMeasurement == nil else { return nil }
        if workflow.isBusy || workflow.isCalculating {
            return AppText.string("jumps.action.busy", language: language)
        }
        if needsMarkAction, let kind = workflow.selectedEvent {
            if kind == .landing, let takeoff = workflow.event(for: .takeoff) {
                let key = JumpLandingHint.key(playing: workflow.isTransportPlaying, frame: workflow.frameIndex, takeoff: takeoff.frameIndex)
                if workflow.event(for: kind) == nil || workflow.isTransportPlaying || workflow.frameIndex <= takeoff.frameIndex {
                    return AppText.string(key, language: language)
                }
            }
            if !workflow.selectedFrameInOrder && workflow.event(for: kind) != nil {
                return AppText.string("jumps.error.events", language: language)
            }
            if workflow.isTransportPlaying { return AppText.string("jumps.action.exactRequired", language: language) }
            if workflow.event(for: kind) != nil { return AppText.string("jumps.action.replace", language: language) }
            return AppText.string("jumps.selector.hint.\(kind.rawValue)", language: language)
        }
        if workflow.metrics != nil { return AppText.string("jumps.results.review", language: language) }
        if workflow.isDropHeightMissingOrInvalid {
            return AppText.string("jumps.dropHeight.requiredHint", language: language)
        }
        if !activeAthletes.contains(where: { $0.id == workflow.activeOwnerID }) {
            return AppText.string("jumps.action.ownerRequired", language: language)
        }
        return AppText.string(workflow.canCalculate ? "jumps.action.ready" : "jumps.error.events", language: language)
    }


    var dropHeightSummary: String {
        workflow.dropHeightSummary
    }

    func compactTime(_ ptsUs: Int64) -> String {
        (Double(ptsUs) / 1_000_000).formatted(.number.precision(.fractionLength(3)).locale(locale))
    }

    func formatPTS(_ ptsUs: Int64) -> String {
        (Double(ptsUs) / 1_000_000).formatted(.number.precision(.fractionLength(0...6)).locale(locale))
    }

    func frameAccessibilityLabel(manifest: JumpVideoManifest, index: Int) -> String {
        let frameWord = AppText.string("jumps.video.frame", language: language)
        let timeWord = AppText.string("jumps.video.time", language: language)
        return frameWord + " " + String(index + 1) + ", " + timeWord + " " + formatPTS(manifest.frames[index].ptsUs) + " s"
    }

    func eventTitleKey(_ kind: JumpEventKind) -> String {
        switch kind {
        case .movementStart: "jumps.event.movementStart"
        case .initialContact: "jumps.event.initialContact"
        case .takeoff: "jumps.event.takeoff"
        case .landing: "jumps.event.landing"
        }
    }

    /// Display-only VIDEO interval preview shown before Calculate.
    ///
    /// Uses only `JumpWorkflowPresentation.timingPreview` (raw PTS differences).
    /// Never enables Calculate, never marks/saves, never mutates workflow, and
    /// never claims physical-clock validation. Empty previews render nothing so
    /// no empty result implies success.
    @ViewBuilder
    func timingPreviewPanel() -> some View {
        let previews = JumpWorkflowPresentation.timingPreview(for: workflow.setup.protocolKey, marks: workflow.events)
        if !previews.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(AppText.string("jumps.timing.preview.title", language: language))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(AppText.string("jumps.timing.preview.source", language: language))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(previews, id: \.id) { preview in
                    HStack(alignment: .firstTextBaseline) {
                        Text(metricName(preview.metricKey, language: language)).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(verbatim: previewDurationText(durationUs: preview.durationUs))
                            .font(.body.weight(.semibold)).monospacedDigit()
                    }
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(metricName(preview.metricKey, language: language) + ", " + previewDurationText(durationUs: preview.durationUs))
                    .accessibilityIdentifier("jumps.preview." + preview.id)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("jumps.preview.panel")
        }
    }

    /// Raw preview duration in milliseconds for display only (`durationUs / 1_000`).
    /// Fixed "ms" SI unit; number grouping/decimal follows the view locale.
    func previewDurationText(durationUs: Int64) -> String {
        (Double(durationUs) / 1_000.0).formatted(.number.precision(.fractionLength(0...3)).locale(locale)) + " ms"
    }
}
#endif
