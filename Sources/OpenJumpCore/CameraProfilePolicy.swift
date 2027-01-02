import Foundation

/// Product-level recording session. A profile never combines values from
/// different cameras. Pure Swift port of the Android `CameraSessionKind`.
public enum CameraSessionKind: String, Codable, Equatable, Sendable {
    case normal = "NORMAL"
    case highSpeed = "HIGH_SPEED"
}

/// Transient per-visit resolution choice. `auto` preserves the historical
/// default; manual choices bind exact dimensions only.
public enum CameraResolutionPreference: String, Codable, CaseIterable, Sendable {
    case auto = "AUTO"
    case hd720p = "HD_720P"
    case fhd1080p = "FHD_1080P"
}

/// One concrete camera recording profile. Pure Swift port of the Android
/// `CameraProductProfile` (without its `init` requires: the product layer
/// only ever builds profiles from real hardware descriptions, and every
/// policy selection below treats unknown sizes as unknown, never relabeled).
public struct CameraProductProfile: Equatable, Hashable, Sendable {
    public let cameraId: String
    public let quality: String
    public let width: Int
    public let height: Int
    public let fps: Int
    public let sessionKind: CameraSessionKind

    public init(
        cameraId: String,
        quality: String,
        width: Int,
        height: Int,
        fps: Int,
        sessionKind: CameraSessionKind
    ) {
        self.cameraId = cameraId
        self.quality = quality
        self.width = width
        self.height = height
        self.fps = fps
        self.sessionKind = sessionKind
    }

    /// 30 fps profiles are the degraded fallback tier.
    public var isDegraded: Bool { fps == 30 }

    /// Stable fallback label for non-UI callers.
    public func label() -> String {
        "\(height)p · \(fps) fps"
    }
}

/// AVFoundation-agnostic description of one `AVCaptureDevice.Format`
/// candidate, built by the iOS capture layer (Slice 2C) from real hardware
/// ranges. `minFPS`/`maxFPS` are the format's frame-rate range bounds;
/// a requested FPS is satisfiable exactly when it lies inside the range.
public struct CaptureFormatDescriptor: Equatable, Sendable {
    public let formatID: Int
    public let width: Int
    public let height: Int
    public let minFPS: Double
    public let maxFPS: Double
    public let isVideoHDRSupported: Bool
    public let isBinned: Bool
    public let mediaSubType: UInt32

    public init(
        formatID: Int,
        width: Int,
        height: Int,
        minFPS: Double,
        maxFPS: Double,
        isVideoHDRSupported: Bool,
        isBinned: Bool,
        mediaSubType: UInt32
    ) {
        self.formatID = formatID
        self.width = width
        self.height = height
        self.minFPS = minFPS
        self.maxFPS = maxFPS
        self.isVideoHDRSupported = isVideoHDRSupported
        self.isBinned = isBinned
        self.mediaSubType = mediaSubType
    }
}

/// Pure product policy shared by iOS capture discovery, settings and tests.
/// Adaptation of the Android `CameraProfilePolicy` to real iPhone rates
/// (30/60/120/240 — never promise 480 fps on iPhone, although `manualRates`
/// preserves an already-saved higher rate for recovery visibility).
public enum CameraProfilePolicy {
    private static let standardRates = [60, 120, 240]

    /// Auto preference order matching the Android 1.6.1 reference: 120,
    /// 60, 240, then the degraded 30 fps fallback.
    public static let autoOrder = [120, 60, 240, 30]

    /// Tolerance covering NTSC rates (e.g. 59.94 / 239.976) and IEEE-754
    /// rounding on `1 / minFrameDuration` without accepting a lower tier.
    public static let fpsMatchTolerance: Double = 0.5

    public static func isManualRate(_ fps: Int) -> Bool {
        fps == 60 || fps >= 120
    }

    /// Keep a saved rate visible for recovery if the camera later rejects it.
    public static func manualRates(known: [Int]? = nil, selected: Int = 0) -> [Int] {
        (standardRates + (known ?? []) + [selected])
            .filter(isManualRate)
            .uniqueSorted()
    }

    public static func chooseAuto(
        profiles: [CameraProductProfile],
        resolution: CameraResolutionPreference = .auto
    ) -> CameraProductProfile? {
        for fps in autoOrder {
            let scoped = filter(profiles, resolution: resolution).filter { $0.fps == fps }
            if let best = scoped.min(by: qualityOrder) {
                return best
            }
        }
        return nil
    }

    public static func choose(
        profiles: [CameraProductProfile],
        preferredFps: Int,
        resolution: CameraResolutionPreference = .auto
    ) -> CameraProductProfile? {
        candidates(profiles: profiles, preferredFps: preferredFps, resolution: resolution).first
    }

    /// Manual requests bind only the exact FPS and the exact resolution;
    /// quality fallback remains within that FPS and never silently switches
    /// resolution. An unset installation preference (`preferredFps <= 0`)
    /// uses the Auto order; with `allowAutoFallback`, the requested rate is
    /// tried first followed by the Auto order.
    public static func candidates(
        profiles: [CameraProductProfile],
        preferredFps: Int,
        resolution: CameraResolutionPreference = .auto,
        allowAutoFallback: Bool = false
    ) -> [CameraProductProfile] {
        let scoped = filter(profiles, resolution: resolution)
        let rates: [Int]
        if preferredFps <= 0 {
            rates = autoOrder
        } else if allowAutoFallback {
            rates = [preferredFps] + autoOrder.filter { $0 != preferredFps }
        } else {
            rates = [preferredFps]
        }
        return rates.flatMap { fps in
            scoped.filter { $0.fps == fps }.sorted(by: qualityOrder)
        }
    }

    /// Visible manual profiles: manual rates only, deterministic order.
    public static func visible(profiles: [CameraProductProfile]) -> [CameraProductProfile] {
        profiles
            .filter { isManualRate($0.fps) }
            .uniqueByProfile()
            .sorted {
                if $0.fps != $1.fps { return $0.fps < $1.fps }
                let rankA = qualityRank($0), rankB = qualityRank($1)
                if rankA != rankB { return rankA < rankB }
                return $0.cameraId < $1.cameraId
            }
    }

    /// REC guard: the bound profile must still satisfy the current manual
    /// request. Auto (`preferredFps <= 0`) accepts any FPS inside the chosen
    /// resolution; a manual FPS requires the exact tuple. Never falls back
    /// to another resolution.
    public static func isCompatible(
        active: CameraProductProfile?,
        preferredFps: Int,
        resolution: CameraResolutionPreference = .auto
    ) -> Bool {
        guard let active else { return false }
        return !candidates(profiles: [active], preferredFps: preferredFps, resolution: resolution).isEmpty
    }

    /// Deterministic best-format selection over AVFoundation-agnostic
    /// descriptors:
    /// - FPS tiers follow the request (exact requested rate first; then the
    ///   Auto order only when `allowAutoFallback` or an Auto request).
    ///   A format satisfies a tier when the requested FPS lies inside its
    ///   `[minFPS, maxFPS]` range.
    /// - Within a tier: non-HDR (SDR) formats first, then exact-resolution
    ///   quality rank (720p before 1080p before unknown sizes, which in a
    ///   manual resolution scope are already excluded), then non-binned
    ///   formats, then ascending `formatID` for full determinism.
    /// - A manual resolution preference binds exact dimensions only: an
    ///   unknown size is excluded, never relabeled.
    public static func selectBestFormat(
        from formats: [CaptureFormatDescriptor],
        preferredFps: Int,
        resolution: CameraResolutionPreference,
        allowAutoFallback: Bool
    ) -> CaptureFormatDescriptor? {
        let scoped = formats.filter { format in
            format.width > 0 && format.height > 0
                && format.minFPS.isFinite && format.maxFPS.isFinite
                && format.minFPS > 0 && format.maxFPS >= format.minFPS
                && matchesResolution(format, resolution: resolution)
            }
        guard !scoped.isEmpty else { return nil }

        let tiers: [Int]
        if preferredFps <= 0 {
            tiers = autoOrder
        } else if allowAutoFallback {
            tiers = [preferredFps] + autoOrder.filter { $0 != preferredFps }
        } else {
            tiers = [preferredFps]
        }

        for tierFps in tiers {
            let tierFormats = scoped.filter {
                Double(tierFps) >= $0.minFPS - Self.fpsMatchTolerance
                    && Double(tierFps) <= $0.maxFPS + Self.fpsMatchTolerance
            }
            if let best = tierFormats.min(by: formatOrder) {
                return best
            }
        }
        return nil
    }

    // MARK: - Internals

    /// Exact dimensions only: an unknown size is excluded, never relabeled
    /// as 720p. `.auto` sees every profile.
    private static func matchesResolution(
        _ profile: CameraProductProfile,
        resolution: CameraResolutionPreference
    ) -> Bool {
        switch resolution {
        case .auto: return true
        case .hd720p: return profile.width == 1280 && profile.height == 720
        case .fhd1080p: return profile.width == 1920 && profile.height == 1080
        }
    }

    private static func matchesResolution(
        _ format: CaptureFormatDescriptor,
        resolution: CameraResolutionPreference
    ) -> Bool {
        switch resolution {
        case .auto: return true
        case .hd720p: return format.width == 1280 && format.height == 720
        case .fhd1080p: return format.width == 1920 && format.height == 1080
        }
    }

    private static func filter(
        _ profiles: [CameraProductProfile],
        resolution: CameraResolutionPreference
    ) -> [CameraProductProfile] {
        profiles.filter { matchesResolution($0, resolution: resolution) }
    }

    private static func qualityRank(_ profile: CameraProductProfile) -> Int {
        if profile.width == 1280 && profile.height == 720 { return 0 }
        if profile.width == 1920 && profile.height == 1080 { return 1 }
        return 2
    }

    private static func qualityRank(_ format: CaptureFormatDescriptor) -> Int {
        if format.width == 1280 && format.height == 720 { return 0 }
        if format.width == 1920 && format.height == 1080 { return 1 }
        return 2
    }

    private static func qualityOrder(
        _ lhs: CameraProductProfile,
        _ rhs: CameraProductProfile
    ) -> Bool {
        let rankA = qualityRank(lhs), rankB = qualityRank(rhs)
        if rankA != rankB { return rankA < rankB }
        return lhs.cameraId < rhs.cameraId
    }

    private static func formatOrder(
        _ lhs: CaptureFormatDescriptor,
        _ rhs: CaptureFormatDescriptor
    ) -> Bool {
        if lhs.isVideoHDRSupported != rhs.isVideoHDRSupported {
            return !lhs.isVideoHDRSupported // SDR first
        }
        let rankA = qualityRank(lhs), rankB = qualityRank(rhs)
        if rankA != rankB { return rankA < rankB }
        if lhs.isBinned != rhs.isBinned {
            return !lhs.isBinned // non-binned first
        }
        return lhs.formatID < rhs.formatID
    }
}

/// Recording FPS preference policy for iOS jumps capture (pure; no
/// persistence owner here — preferences storage stays in the app layer).
public enum RecordingFpsPolicy {
    /// Installation suggestion for jumps capture before any explicit choice.
    public static let defaultPreferredFpsForJumps = 240
    /// Installation suggestion for the independent Encoder camera.
    public static let defaultPreferredFpsForEncoder = 60
    /// Stored representation of Auto.
    public static let autoFps = 0

    /// Negative stored values normalize to Auto; every non-negative stored
    /// rate (including a recovered legacy/manual one) is preserved as-is.
    public static func normalizePreferredFps(_ fps: Int) -> Int {
        fps > 0 ? fps : autoFps
    }

    /// Normalization for a persisted settings value: Auto, 60, and manual
    /// high-speed rates up to the recoverable 480 ceiling survive; 30 fps,
    /// negative values and implausible rates resolve to Auto. Mirrors Android
    /// `CameraSettings.normalizePreferredFps` before hardware discovery while
    /// refusing corrupt values such as 999.
    public static func normalizeStoredFps(_ fps: Int) -> Int {
        guard fps == autoFps else {
            return (fps == 60 || (fps >= 120 && fps <= 480)) ? fps : autoFps
        }
        return autoFps
    }

    public struct StoredResolution: Equatable, Sendable {
        public let jumpFps: Int
        public let encoderFps: Int
        public let persistJump: Bool
        public let persistEncoder: Bool
        public let markSplitDone: Bool
    }

    /// Pure resolution of the one-time Jumps/Encoder split (Android
    /// `RecordingFpsPolicy.splitWrites` equivalent). Fresh installs use the
    /// installation defaults (240/60); a legacy single value seeds both
    /// modes once; after the split each side is independent.
    public static func resolveStored(
        jumpRaw: Int?,
        encoderRaw: Int?,
        splitDone: Bool
    ) -> StoredResolution {
        let jumpFps = jumpRaw.map(normalizeStoredFps) ?? defaultPreferredFpsForJumps
        let encoderFps: Int
        if let encoderRaw {
            encoderFps = normalizeStoredFps(encoderRaw)
        } else if !splitDone, let jumpRaw {
            encoderFps = normalizeStoredFps(jumpRaw)
        } else {
            encoderFps = defaultPreferredFpsForEncoder
        }
        return StoredResolution(
            jumpFps: jumpFps,
            encoderFps: encoderFps,
            persistJump: !splitDone || jumpRaw == nil,
            persistEncoder: !splitDone || encoderRaw == nil,
            markSplitDone: !splitDone
        )
    }

    /// Manual-rate list offered by the UI: standard rates plus any known or
    /// currently selected rate worth keeping visible for recovery.
    public static func effectiveCandidates(known: [Int]? = nil, selected: Int = 0) -> [Int] {
        CameraProfilePolicy.manualRates(known: known, selected: selected)
    }
}

private extension Array where Element: Equatable {
    func uniqueSorted() -> [Element] where Element == Int {
        Array(Set(self)).sorted()
    }
}

private extension Array where Element == CameraProductProfile {
    func uniqueByProfile() -> [CameraProductProfile] {
        var seen = Set<CameraProductProfile>()
        return filter { seen.insert($0).inserted }
    }
}
