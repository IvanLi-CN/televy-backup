import AppKit
import Combine
import Darwin
import Foundation
import ServiceManagement
import SwiftUI

extension Notification.Name {
    static let snapshotBrowseDidStart = Notification.Name("TelevyBackup.snapshotBrowseDidStart")
    static let snapshotBrowseDidFinish = Notification.Name("TelevyBackup.snapshotBrowseDidFinish")
    static let snapshotBrowseDidMount = Notification.Name("TelevyBackup.snapshotBrowseDidMount")
    static let snapshotBrowseDidEjectStart = Notification.Name("TelevyBackup.snapshotBrowseDidEjectStart")
    static let snapshotBrowseDidEjectFinish = Notification.Name("TelevyBackup.snapshotBrowseDidEjectFinish")
    static let snapshotBrowseDidUnmount = Notification.Name("TelevyBackup.snapshotBrowseDidUnmount")
}

// Popover size is driven by real SwiftUI fitting height (sizeThatFits) and then clamped.
// Keep these constants centralized so AppDelegate + tests agree on the exact behavior.
enum PopoverAutoSize {
    static let width: CGFloat = 360
    static let minHeight: CGFloat = 320
    static let maxHeight: CGFloat = 720
    static let updateThreshold: CGFloat = 1

    static func clampHeight(_ h: CGFloat) -> CGFloat {
        // Avoid fractional resize jitter; keep behavior stable across runs.
        let snapped = ceil(h)
        return max(minHeight, min(maxHeight, snapped))
    }

    static func clampedHeightThatFits(_ host: NSHostingController<AnyView>) -> CGFloat {
        // Prefer real SwiftUI fitting size over hand-maintained "chrome height" estimates.
        let s = host.sizeThatFits(in: NSSize(width: width, height: 10_000))
        return clampHeight(s.height)
    }
}

fileprivate func isDevAppVariant() -> Bool {
    (Bundle.main.bundleIdentifier ?? "").hasSuffix(".dev")
}

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let state: NSVisualEffectView.State

    func makeNSView(context _: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = state
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context _: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

final class ModelStore {
    static let shared = AppModel()
}

struct ManagedServiceStatus: Decodable, Equatable {
    let installed: Bool
    let launchdLoaded: Bool
    let environmentMatch: Bool?
    let version: String?
    let configDir: String?
    let dataDir: String?

    var stateTitle: String {
        guard installed else { return "Off" }
        if environmentMatch == false { return "Directory conflict" }
        if !launchdLoaded { return "Needs update" }
        return "Running in background"
    }

    var stateSymbol: String {
        guard installed else { return "moon.zzz" }
        if environmentMatch == false { return "exclamationmark.triangle" }
        if !launchdLoaded { return "arrow.triangle.2.circlepath" }
        return "checkmark.circle"
    }
}

private struct SnapshotAccessMigrationPrepareResult: Decodable {
    let prepared: Bool
    let migrationState: String?
    let migrationId: String?
    let migrationOwner: String?
}

private struct SnapshotAccessMigrationRollbackResult: Decodable {
    let rolledBack: Bool
}

private struct LocalSnapshotAccessStatus: Decodable {
    let serviceReachable: Bool
    let accessAppPath: String?
    let accessAppVersion: String?
}

private struct AppRuntimeKey: EnvironmentKey {
    static let defaultValue = ModelStore.shared
}

extension EnvironmentValues {
    var appRuntime: AppModel {
        get { self[AppRuntimeKey.self] }
        set { self[AppRuntimeKey.self] = newValue }
    }
}

final class AppModel {
    let statusStore = StatusStore()
    let settingsStore = SettingsStore()
    let runHistoryStore = RunHistoryStore()
    let taskPresentationStore = TaskPresentationStore()
    let diagnosticsStore = DiagnosticsStore()
    let mainWindowNavigationStore = MainWindowNavigationStore()
    enum ShutdownPresentation {
        case stopping
        case failed(String)
    }

    var sourcePath: String { get { settingsStore.sourcePath } set { settingsStore.sourcePath = newValue } }
    var label: String { get { settingsStore.label } set { settingsStore.label = newValue } }
    var chatId: String { get { settingsStore.chatId } set { settingsStore.chatId = newValue } }
    var botTokenDraft: String { get { settingsStore.botTokenDraft } set { settingsStore.botTokenDraft = newValue } }
    var botTokenDraftIsMasked: Bool { get { settingsStore.botTokenDraftIsMasked } set { settingsStore.botTokenDraftIsMasked = newValue } }
    var mtprotoApiId: String { get { settingsStore.mtprotoApiId } set { settingsStore.mtprotoApiId = newValue } }
    var mtprotoApiHashDraft: String { get { settingsStore.mtprotoApiHashDraft } set { settingsStore.mtprotoApiHashDraft = newValue } }
    var mtprotoApiHashDraftIsMasked: Bool { get { settingsStore.mtprotoApiHashDraftIsMasked } set { settingsStore.mtprotoApiHashDraftIsMasked = newValue } }
    var scheduleEnabled: Bool { get { settingsStore.scheduleEnabled } set { settingsStore.scheduleEnabled = newValue } }
    var scheduleKind: String { get { settingsStore.scheduleKind } set { settingsStore.scheduleKind = newValue } }
    var telegramOk: Bool { get { settingsStore.telegramOk } set { settingsStore.telegramOk = newValue } }
    var telegramStatusText: String { get { settingsStore.telegramStatusText } set { settingsStore.telegramStatusText = newValue } }
    var botTokenPresent: Bool { get { settingsStore.botTokenPresent } set { settingsStore.botTokenPresent = newValue } }
    var masterKeyPresent: Bool { get { settingsStore.masterKeyPresent } set { settingsStore.masterKeyPresent = newValue } }
    var mtprotoApiHashPresent: Bool { get { settingsStore.mtprotoApiHashPresent } set { settingsStore.mtprotoApiHashPresent = newValue } }
    var mtprotoSessionPresent: Bool { get { settingsStore.mtprotoSessionPresent } set { settingsStore.mtprotoSessionPresent = newValue } }
    var secretPresenceKnown: Bool { get { settingsStore.secretPresenceKnown } set { settingsStore.secretPresenceKnown = newValue } }
    var secretPresenceFetchInFlight: Bool { get { settingsStore.secretPresenceFetchInFlight } set { settingsStore.secretPresenceFetchInFlight = newValue } }
    var telegramValidateOk: Bool? { get { settingsStore.telegramValidateOk } set { settingsStore.telegramValidateOk = newValue } }
    var telegramValidateText: String { get { settingsStore.telegramValidateText } set { settingsStore.telegramValidateText = newValue } }
    var refreshInFlight: Bool { get { settingsStore.refreshInFlight } set { settingsStore.refreshInFlight = newValue } }

    var toastText: String? { get { taskPresentationStore.toastText } set { taskPresentationStore.toastText = newValue } }
    var toastIsError: Bool { get { taskPresentationStore.toastIsError } set { taskPresentationStore.toastIsError = newValue } }
    var shutdownPresentation: ShutdownPresentation? { get { taskPresentationStore.shutdownPresentation } set { taskPresentationStore.shutdownPresentation = newValue } }

    var lastRunOk: Bool? = nil
    var lastRunErrorCode: String? = nil

    var isRunning: Bool { get { taskPresentationStore.isRunning } set { taskPresentationStore.isRunning = newValue } }
    var phase: String { get { taskPresentationStore.phase } set { taskPresentationStore.phase = newValue } }
    var activeTask: ActiveTask? { get { taskPresentationStore.activeTask } set { taskPresentationStore.activeTask = newValue } }
    var backupRequest: BackupRequestPresentation? {
        get { taskPresentationStore.backupRequest }
        set { taskPresentationStore.backupRequest = newValue }
    }
    var backupStopRequest: BackupStopPresentation? {
        get { taskPresentationStore.backupStopRequest }
        set { taskPresentationStore.backupStopRequest = newValue }
    }

    var lastBytesUploaded: Int64 = 0
    var lastBytesDeduped: Int64 = 0
    var lastDurationSeconds: Double = 0
    var lastRunAt: Date?

    var currentBytesUploaded: Int64 = 0
    var currentBytesDeduped: Int64 = 0
    var taskStartedAt: Date?

    var statusSnapshot: StatusSnapshot? {
        get { statusStore.snapshot }
        set {
            if let newValue { statusStore.ingest(newValue) }
        }
    }
    var statusSnapshotReceivedAt: Date? { statusStore.receivedAt }
    // UI -> AppKit invalidation signal. AppDelegate recomputes popover height using sizeThatFits.
    var popoverResizeToken: Int { get { taskPresentationStore.popoverResizeToken } set { taskPresentationStore.popoverResizeToken = newValue } }
    var runHistory: [RunLogSummary] { get { runHistoryStore.runs } set { runHistoryStore.runs = newValue } }
    var runHistoryRefreshInFlight: Bool { get { runHistoryStore.refreshInFlight } set { runHistoryStore.refreshInFlight = newValue } }
    var targetRateEstimates: [String: TargetRateEstimate] { get { taskPresentationStore.targetRateEstimates } set { taskPresentationStore.targetRateEstimates = newValue } }

    private let fileLogQueue = DispatchQueue(label: "TelevyBackup.uiLog", qos: .utility)
    private var didWriteStartupLog: Bool = false
    private var didShowUiLogWriteErrorToast: Bool = false
    private var didReportWindowActivationPolicyFailure: Bool = false
    private var settingsWindow: NSWindow? = nil
    private var mainWindow: NSWindow? = nil
    var closePopoverForTargetNavigation: (() -> Void)?
    private var lastTaskKind: String? = nil
    private var lastTaskState: String? = nil
    private let launchOverrides: LaunchOverrides = .parse(CommandLine.arguments)
    private let uiDemoSandboxRunID: String = UUID().uuidString
    let appearanceOverride: AppAppearanceOverride = .fromEnvironment()

    private enum UIDemo {
        static var enabled: Bool {
            ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_DEMO"] == "1"
        }

        static var scene: String {
            ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_DEMO_SCENE"] ?? ""
        }

        static var isMainWindow: Bool {
            enabled && scene.hasPrefix("main-window")
        }
    }

    struct StatusActivityItem: Identifiable {
        let id = UUID()
        let at: Date
        let text: String
    }

    struct ActiveTaskError {
        var code: String
        var message: String?
    }

    struct ActiveTask: Identifiable {
        var id: String // taskId
        var kind: String
        var state: String

        var targetId: String?
        var snapshotId: String?
        var progress: StatusProgress?

        var startedAt: Date
        var updatedAt: Date
        var error: ActiveTaskError?
    }

    private struct BackupEnqueueResponse: Decodable {
        var batchId: String
        var disposition: String
        var targetIds: [String]
    }

    private struct BackupStopResponse: Decodable {
        var cancellationRequested: Bool
        var clearedTargetIds: [String]
    }

    private struct CommandErrorEnvelope: Decodable {
        var code: String?
        var message: String?
    }

    var statusActivity: [StatusActivityItem] {
        get { diagnosticsStore.statusActivity }
        set { diagnosticsStore.statusActivity = newValue }
    }
    private var statusStaleLevel: Int = 0
    private var statusStaleTimer: DispatchSourceTimer? = nil
    private var statusPollTimer: DispatchSourceTimer? = nil
    private var lastNotifiedRunFinishedAtByTargetId: [String: String] = [:]
    private var lastObservedTargetStateByTargetId: [String: String] = [:]

    private var statusStreamTask: Process? = nil
    private var statusStreamReconnectWork: DispatchWorkItem? = nil
    private var statusStreamBackoffSeconds: Double = 0.5
    var onStatusStreamEnded: (() -> Void)?
    private var daemonTask: Process? = nil
    private var snapshotAccessTask: Process? = nil
    private var snapshotAccessRegistrationInFlight = false
    private var snapshotAccessRegistrationReady = false
    private var snapshotAccessRegistrationWaiters: [((Bool, String?) -> Void)] = []
    private var daemonIpcRetryWork: DispatchWorkItem? = nil
    private var lastDaemonStartAttemptAt: Date? = nil
    // Daemon startup and IPC readiness are blocking subprocess/socket work. UI entry points that
    // must appear immediately (the status popover) hand it to this serial queue instead of waiting
    // on the main thread.
    private let runtimeRecoveryQueue = DispatchQueue(label: "televybackup.gui.runtime-recovery", qos: .utility)
    private let daemonRuntimeLock = NSLock()
    private var popoverRuntimeRecoveryInFlight = false
    private var popoverRuntimeRecoveredAt: Date? = nil
    private var daemonSpawnInFlight = false
    private var daemonRuntimeShutdownInProgress = false
    private var lastRateSampleByTargetId: [String: RateSample] = [:]
    private var didRecoverSnapshotBrowseSessions = false
    private var snapshotBrowseRecoveryInFlight = false
    private var snapshotBrowseRecoveryWaiters: [((Result<Void, ControlRequestFailure>) -> Void)] = []
    private var snapshotBrowseRecoveryRetryWork: DispatchWorkItem?
    private let snapshotBrowseRecoveryLock = NSLock()
    private var browseUnmountObservers: [String: NSObjectProtocol] = [:]
    private var browseUnmountTimers: [String: DispatchSourceTimer] = [:]
    private var browseOrphanCleanupTimers: [String: DispatchSourceTimer] = [:]
    private struct BrowseMount {
        let sessionId: String
        let mountRoot: URL
    }
    private var browseMountsByTargetId: [String: BrowseMount] = [:]
    private var browseTargetsInFlight: Set<String> = []
    private var browseEjectTargetsInFlight: Set<String> = []
    private let browseMountLock = NSLock()
    private let guiOwnedProcessLock = NSLock()
    private var guiOwnedProcesses: [ObjectIdentifier: Process] = [:]
#if TELEVYBACKUP_TESTING
    var testingUsesProductionSnapshotAccessConfiguration: Bool?
    var testingIsProductionAppVariant: Bool?

    func testingTelevybackupToolEnv() -> [String: String] {
        televybackupToolEnv()
    }
#endif
    var menuQuickActionFailureHandler: ((String) -> Void)? = nil
    var persistentWindowPresentationHandler: ((NSWindow, String) -> Void)? = nil

    func hasEnabledSchedule() -> Bool {
        scheduleEnabled
    }

    func guiControlDataDirURL() -> URL {
        effectiveDataDirURL()
    }

    func browseTargetInFinder(
        targetId: String,
        allowCachedCatalog: Bool = false,
        completion: @escaping (Result<Void, ControlRequestFailure>) -> Void
    ) {
        appendLog("INFO: browse mount requested target=\(targetId)")
        setBrowseTargetInFlight(targetId, active: true)
        NotificationCenter.default.post(
            name: .snapshotBrowseDidStart,
            object: nil,
            userInfo: ["targetId": targetId]
        )
        let finish: (Result<Void, ControlRequestFailure>) -> Void = { result in
            DispatchQueue.main.async {
                self.setBrowseTargetInFlight(targetId, active: false)
                var userInfo: [String: Any] = ["targetId": targetId]
                if case let .failure(error) = result {
                    userInfo["errorCode"] = error.code
                }
                NotificationCenter.default.post(
                    name: .snapshotBrowseDidFinish,
                    object: nil,
                    userInfo: userInfo
                )
                completion(result)
            }
        }
        recoverSnapshotBrowseSessions { recovery in
            guard case .success = recovery else {
                if case let .failure(error) = recovery {
                    self.appendLog("WARN: browse mount recovery failed code=\(error.code)")
                    finish(.failure(error))
                }
                return
            }
            self.mountTargetInFinder(
                targetId: targetId,
                allowCachedCatalog: allowCachedCatalog,
                completion: finish
            )
        }
    }

    private func mountTargetInFinder(
        targetId: String,
        allowCachedCatalog: Bool,
        completion: @escaping (Result<Void, ControlRequestFailure>) -> Void
    ) {
        let socketPath = controlSocketPath()
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<SnapshotBrowseMountResponse, ControlRequestFailure> = ControlIPCClient.request(
                socketPath: socketPath,
                method: "snapshot.browse.mount",
                params: [
                    "targetId": targetId,
                    "allowCachedCatalog": allowCachedCatalog,
                ],
                timeoutSeconds: 75
            )
            switch result {
            case let .failure(error):
                self.appendLog("WARN: browse mount request failed target=\(targetId) code=\(error.code)")
                DispatchQueue.main.async { completion(.failure(error)) }
            case let .success(mount):
                let mountRoot = self.guiControlDataDirURL()
                    .appendingPathComponent("mounts", isDirectory: true)
                    .appendingPathComponent(mount.sessionId, isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: mountRoot, withIntermediateDirectories: true)
                    let task = Process()
                    task.executableURL = URL(fileURLWithPath: "/sbin/mount_webdav")
                    task.arguments = ["-S", "-v", mount.volumeName, mount.mount.url, mountRoot.path]
                    let outputPipe = Pipe()
                    task.standardOutput = outputPipe
                    task.standardError = outputPipe
                    try task.run()
                    task.waitUntilExit()
                    guard task.terminationStatus == 0 else {
                        let output = String(
                            decoding: outputPipe.fileHandleForReading.readDataToEndOfFile(),
                            as: UTF8.self
                        ).trimmingCharacters(in: .whitespacesAndNewlines)
                        self.appendLog("WARN: mount_webdav failed target=\(targetId) exit=\(task.terminationStatus)")
                        self.cleanupBrowseMount(sessionId: mount.sessionId, mountRoot: mountRoot, socketPath: socketPath)
                        DispatchQueue.main.async {
                            completion(.failure(ControlRequestFailure(
                                code: "snapshot.browse.mount_failed",
                                message: output.isEmpty
                                    ? "The backup volume could not be mounted in Finder. See ui.log for the mount command result."
                                    : "The backup volume could not be mounted in Finder. See ui.log for the mount command result.",
                                retryable: true
                            )))
                        }
                        return
                    }
                    guard self.waitForMountedBrowseVolume(mountRoot, timeoutSeconds: 30) else {
                        self.appendLog("WARN: WebDAV mount did not appear in the kernel mount table target=\(targetId)")
                        self.cleanupBrowseMount(sessionId: mount.sessionId, mountRoot: mountRoot, socketPath: socketPath)
                        DispatchQueue.main.async {
                            completion(.failure(ControlRequestFailure(
                                code: "snapshot.browse.mount_failed",
                                message: "The backup volume did not become available in Finder.",
                                retryable: true
                            )))
                        }
                        return
                    }
                    self.observeBrowseUnmount(sessionId: mount.sessionId, mountRoot: mountRoot, socketPath: socketPath)
                    self.browseMountLock.lock()
                    self.browseMountsByTargetId[targetId] = BrowseMount(sessionId: mount.sessionId, mountRoot: mountRoot)
                    self.browseMountLock.unlock()
                    self.appendLog("INFO: WebDAV browse volume mounted target=\(targetId) session=\(mount.sessionId)")
#if TELEVYBACKUP_GUI_LIFECYCLE_TESTING
                    if ProcessInfo.processInfo.environment["TELEVYBACKUP_BROWSE_HIL_NO_OPEN"] != "1" {
                        NSWorkspace.shared.open(mountRoot)
                    }
#else
                    NSWorkspace.shared.open(mountRoot)
#endif
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(
                            name: .snapshotBrowseDidMount,
                            object: nil,
                            userInfo: ["targetId": targetId, "sessionId": mount.sessionId]
                        )
                        completion(.success(()))
                    }
                } catch {
                    self.appendLog("WARN: browse mount setup failed target=\(targetId) error=\(error.localizedDescription)")
                    self.cleanupBrowseMount(sessionId: mount.sessionId, mountRoot: mountRoot, socketPath: socketPath)
                    DispatchQueue.main.async {
                        completion(.failure(ControlRequestFailure(code: "snapshot.browse.mount_failed", message: "The backup volume could not be mounted in Finder.", retryable: true)))
                    }
                }
            }
        }
    }

    private func waitForMountedBrowseVolume(_ mountRoot: URL, timeoutSeconds: Double) -> Bool {
        let expectedPath = canonicalBrowsePath(mountRoot)
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        repeat {
            if mountedBrowseVolumePaths()?.contains(expectedPath) == true {
                return true
            }
            if Date() >= deadline { break }
            Thread.sleep(forTimeInterval: 0.1)
        } while true
        return false
    }

    func unmountTargetInFinder(
        targetId: String,
        completion: @escaping (Result<Void, ControlRequestFailure>) -> Void
    ) {
        browseMountLock.lock()
        let mount = browseMountsByTargetId[targetId]
        browseMountLock.unlock()
        guard let mount else {
            completion(.success(()))
            return
        }
        setBrowseEjectInFlight(targetId, active: true)
        NotificationCenter.default.post(
            name: .snapshotBrowseDidEjectStart,
            object: nil,
            userInfo: ["targetId": targetId, "sessionId": mount.sessionId]
        )
        let socketPath = controlSocketPath()
        DispatchQueue.global(qos: .utility).async {
            let result: Result<ControlAckResponse, ControlRequestFailure> = ControlIPCClient.request(
                socketPath: socketPath,
                method: "snapshot.browse.unmount",
                params: ["sessionId": mount.sessionId]
            )
            guard case .success = result else {
                self.setBrowseEjectInFlight(targetId, active: false)
                self.postBrowseEjectFinish(targetId: targetId)
                self.scheduleBrowseMountCleanupRetry(
                    sessionId: mount.sessionId,
                    mountRoot: mount.mountRoot,
                    socketPath: socketPath
                )
                DispatchQueue.main.async {
                    if case let .failure(error) = result {
                        completion(.failure(error))
                    }
                }
                return
            }
            guard self.waitForBrowseVolumeUnmount(at: mount.mountRoot.path) else {
                self.setBrowseEjectInFlight(targetId, active: false)
                self.postBrowseEjectFinish(targetId: targetId)
                self.scheduleBrowseMountCleanupRetry(
                    sessionId: mount.sessionId,
                    mountRoot: mount.mountRoot,
                    socketPath: socketPath
                )
                DispatchQueue.main.async {
                    completion(.failure(ControlRequestFailure(
                        code: "snapshot.browse.unmount_failed",
                        message: "The backup volume is still mounted in Finder.",
                        retryable: true
                    )))
                }
                return
            }
            self.finishBrowseMountCleanup(sessionId: mount.sessionId, mountRoot: mount.mountRoot)
            DispatchQueue.main.async {
                completion(.success(()))
            }
        }
    }

    private func observeBrowseUnmount(sessionId: String, mountRoot: URL, socketPath: String) {
        DispatchQueue.main.async {
            let center = NSWorkspace.shared.notificationCenter
            let token = center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] notification in
                guard let self,
                      let volumeURL = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
                      canonicalBrowsePath(volumeURL) == canonicalBrowsePath(mountRoot)
                else { return }
                self.cleanupBrowseMount(sessionId: sessionId, mountRoot: mountRoot, socketPath: socketPath)
            }
            self.browseUnmountObservers[sessionId] = token
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 5, repeating: 5)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let mountedPath = canonicalBrowsePath(mountRoot)
                if let mountedVolumes = self.mountedBrowseVolumePaths() {
                    let mounted = mountedVolumes.contains(mountedPath)
                    if !mounted {
                        self.cleanupBrowseMount(sessionId: sessionId, mountRoot: mountRoot, socketPath: socketPath)
                    }
                }
            }
            timer.resume()
            self.browseUnmountTimers[sessionId] = timer
        }
    }

    private func cleanupBrowseMount(sessionId: String, mountRoot: URL, socketPath: String) {
        let result = ControlIPCClient.request(
            socketPath: socketPath,
            method: "snapshot.browse.unmount",
            params: ["sessionId": sessionId]
        ) as Result<ControlAckResponse, ControlRequestFailure>
        guard case .success = result else {
            scheduleBrowseMountCleanupRetry(sessionId: sessionId, mountRoot: mountRoot, socketPath: socketPath)
            return
        }
        guard unmountBrowseVolume(at: mountRoot.path) else {
            scheduleBrowseMountCleanupRetry(sessionId: sessionId, mountRoot: mountRoot, socketPath: socketPath)
            return
        }
        finishBrowseMountCleanup(sessionId: sessionId, mountRoot: mountRoot)
    }

    private func scheduleBrowseMountCleanupRetry(sessionId: String, mountRoot: URL, socketPath: String) {
        DispatchQueue.main.async {
            guard self.browseOrphanCleanupTimers[sessionId] == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 2, repeating: 2)
            timer.setEventHandler { [weak self] in
                self?.cleanupBrowseMount(sessionId: sessionId, mountRoot: mountRoot, socketPath: socketPath)
            }
            timer.resume()
            self.browseOrphanCleanupTimers[sessionId] = timer
        }
    }

    private func finishBrowseMountCleanup(sessionId: String, mountRoot: URL) {
        DispatchQueue.main.async {
            let targetId = self.clearBrowseMountTracking(sessionId: sessionId)
            var userInfo: [String: Any] = ["sessionId": sessionId]
            if let targetId {
                self.setBrowseEjectInFlight(targetId, active: false)
                self.postBrowseEjectFinish(targetId: targetId)
                userInfo["targetId"] = targetId
            }
            NotificationCenter.default.post(name: .snapshotBrowseDidUnmount, object: nil, userInfo: userInfo)
            self.removeBrowseMountDirectory(sessionId: sessionId, mountRoot: mountRoot)
        }
    }

    @discardableResult
    private func clearBrowseMountTracking(sessionId: String) -> String? {
        browseMountLock.lock()
        let targetId = browseMountsByTargetId.first(where: { $0.value.sessionId == sessionId })?.key
        browseMountsByTargetId = browseMountsByTargetId.filter { $0.value.sessionId != sessionId }
        browseMountLock.unlock()
        if let token = browseUnmountObservers.removeValue(forKey: sessionId) {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        if let timer = browseUnmountTimers.removeValue(forKey: sessionId) {
            timer.cancel()
        }
        if let timer = browseOrphanCleanupTimers.removeValue(forKey: sessionId) {
            timer.cancel()
        }
        return targetId
    }

    private func postBrowseEjectFinish(targetId: String) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .snapshotBrowseDidEjectFinish,
                object: nil,
                userInfo: ["targetId": targetId]
            )
        }
    }

    private func removeBrowseMountDirectory(sessionId: String, mountRoot: URL) {
        let mountsRoot = guiControlDataDirURL()
            .appendingPathComponent("mounts", isDirectory: true)
        let candidate = mountRoot.standardizedFileURL
        let canonicalMountsRoot = mountsRoot.standardizedFileURL
        guard candidate.path.hasPrefix(canonicalMountsRoot.path + "/"), candidate.lastPathComponent == sessionId else { return }
        try? FileManager.default.removeItem(at: candidate)
    }

    private func canonicalBrowsePath(_ url: URL) -> String {
        // WebDAV mount roots can block while resolving symlinks after the volume disappears.
        // The GUI owns this path and compares it with getmntinfo output, so lexical normalization
        // is sufficient and keeps lifecycle polling off the filesystem I/O path.
        url.standardizedFileURL.path
    }

    private func canonicalBrowsePath(_ path: String) -> String {
        canonicalBrowsePath(URL(fileURLWithPath: path))
    }

    private func mountedBrowseVolumePaths() -> Set<String>? {
        var mountBuffer: UnsafeMutablePointer<statfs>?
        let mountCount = getmntinfo(&mountBuffer, MNT_NOWAIT)
        guard mountCount >= 0, mountCount == 0 || mountBuffer != nil else {
            return nil
        }
        guard let mountBuffer else { return [] }

        return Set((0..<Int(mountCount)).map { index in
            var mountPath = mountBuffer[index].f_mntonname
            let capacity = MemoryLayout.size(ofValue: mountPath)
            let path = withUnsafePointer(to: &mountPath) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                    String(cString: $0)
                }
            }
            return canonicalBrowsePath(path)
        })
    }

    private func unmountBrowseVolume(at path: String) -> Bool {
        let canonicalPath = canonicalBrowsePath(path)
        guard let mountedPaths = mountedBrowseVolumePaths() else { return false }
        guard mountedPaths.contains(canonicalPath) else { return true }

        if runBrowseUnmountCommand(
            executablePath: "/sbin/umount",
            arguments: [canonicalPath],
            expectedPath: canonicalPath
        ) {
            return true
        }

        // Finder can keep a WebDAV mount busy while it transitions into or out of the
        // browsing view. An explicit eject must complete that user-requested operation,
        // so fall back to Disk Arbitration's force unmount for this GUI-owned mount.
        appendLog("INFO: retrying busy browse volume unmount with diskutil force")
        return runBrowseUnmountCommand(
            executablePath: "/usr/sbin/diskutil",
            arguments: ["unmount", "force", canonicalPath],
            expectedPath: canonicalPath
        )
    }

    private func runBrowseUnmountCommand(
        executablePath: String,
        arguments: [String],
        expectedPath: String
    ) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executablePath)
        task.arguments = arguments
        do {
            try task.run()
        } catch {
            appendLog("WARN: failed to start browse volume unmount command \(executablePath): \(error)")
            return false
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            appendLog("WARN: browse volume unmount failed command=\(executablePath) exit=\(task.terminationStatus)")
            return false
        }
        guard let remainingPaths = mountedBrowseVolumePaths() else { return false }
        return !remainingPaths.contains(expectedPath)
    }

    private func waitForBrowseVolumeUnmount(at path: String) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        repeat {
            if unmountBrowseVolume(at: path) {
                return true
            }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        return false
    }

    private func unmountBrowseSessionBeforeTermination(sessionId: String, socketPath: String) -> Bool {
        for attempt in 0..<3 {
            let result: Result<ControlAckResponse, ControlRequestFailure> = ControlIPCClient.request(
                socketPath: socketPath,
                method: "snapshot.browse.unmount",
                params: ["sessionId": sessionId],
                timeoutSeconds: 5
            )
            if case .success = result { return true }
            if attempt < 2 { Thread.sleep(forTimeInterval: 0.25) }
        }
        return false
    }

    @discardableResult
    func unmountAllBrowseVolumesForTermination() -> Bool {
        browseMountLock.lock()
        let mounts = Array(browseMountsByTargetId.values)
        browseMountLock.unlock()

        let socketPath = controlSocketPath()
        var allUnmounted = true
        for mount in mounts {
            let daemonUnmounted = unmountBrowseSessionBeforeTermination(
                sessionId: mount.sessionId,
                socketPath: socketPath
            )
            let volumeUnmounted = unmountBrowseVolume(at: mount.mountRoot.path)
            if daemonUnmounted && volumeUnmounted {
                clearBrowseMountTracking(sessionId: mount.sessionId)
                removeBrowseMountDirectory(sessionId: mount.sessionId, mountRoot: mount.mountRoot)
            } else {
                allUnmounted = false
                scheduleBrowseMountCleanupRetry(
                    sessionId: mount.sessionId,
                    mountRoot: mount.mountRoot,
                    socketPath: socketPath
                )
            }
        }
        return allUnmounted
    }

    private func recoverSnapshotBrowseSessions(
        completion: ((Result<Void, ControlRequestFailure>) -> Void)? = nil
    ) {
        snapshotBrowseRecoveryLock.lock()
        if didRecoverSnapshotBrowseSessions {
            snapshotBrowseRecoveryLock.unlock()
            if let completion {
                DispatchQueue.main.async { completion(.success(())) }
            }
            return
        }
        if let completion {
            snapshotBrowseRecoveryWaiters.append(completion)
        }
        guard !snapshotBrowseRecoveryInFlight else {
            snapshotBrowseRecoveryLock.unlock()
            return
        }
        snapshotBrowseRecoveryInFlight = true
        snapshotBrowseRecoveryLock.unlock()

        let socketPath = controlSocketPath()
        DispatchQueue.global(qos: .utility).async {
            let recovery: Result<ControlAckResponse, ControlRequestFailure> = ControlIPCClient.request(
                socketPath: socketPath,
                method: "snapshot.browse.recover",
                timeoutSeconds: 5
            )
            let result: Result<Void, ControlRequestFailure>
            switch recovery {
            case .failure(let error):
                result = .failure(error)
            case .success:
                if self.cleanupOrphanedBrowseMounts() {
                    result = .success(())
                } else {
                    result = .failure(ControlRequestFailure(
                        code: "snapshot.browse.recovery_failed",
                        message: "Existing Finder backup volumes could not be cleaned up safely.",
                        retryable: true
                    ))
                }
            }
            self.completeSnapshotBrowseRecovery(result)
        }
    }

    func recoverSnapshotBrowseSessionsIfNeeded() {
        recoverSnapshotBrowseSessions()
    }

    private func completeSnapshotBrowseRecovery(_ result: Result<Void, ControlRequestFailure>) {
        snapshotBrowseRecoveryLock.lock()
        snapshotBrowseRecoveryInFlight = false
        if case .success = result {
            didRecoverSnapshotBrowseSessions = true
        }
        let waiters = snapshotBrowseRecoveryWaiters
        snapshotBrowseRecoveryWaiters.removeAll()
        snapshotBrowseRecoveryLock.unlock()

        if case .failure = result {
            scheduleSnapshotBrowseRecoveryRetry()
        }
        for waiter in waiters {
            DispatchQueue.main.async {
                waiter(result)
            }
        }
    }

    private func scheduleSnapshotBrowseRecoveryRetry() {
        DispatchQueue.main.async {
            guard self.snapshotBrowseRecoveryRetryWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.snapshotBrowseRecoveryRetryWork = nil
                self.recoverSnapshotBrowseSessions()
            }
            self.snapshotBrowseRecoveryRetryWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        }
    }

    private func invalidateSnapshotBrowseRecovery() {
        snapshotBrowseRecoveryLock.lock()
        didRecoverSnapshotBrowseSessions = false
        snapshotBrowseRecoveryLock.unlock()
    }

    private func cleanupOrphanedBrowseMounts() -> Bool {
        let mountsRoot = guiControlDataDirURL()
            .appendingPathComponent("mounts", isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard FileManager.default.fileExists(atPath: mountsRoot.path) else { return true }
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: mountsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ), let mountedPaths = mountedBrowseVolumePaths() else { return false }

        var allCleaned = true
        for entry in entries {
            let sessionId = entry.lastPathComponent
            guard sessionId.hasPrefix("browse_"), sessionId.count > "browse_".count else { continue }
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let candidate = entry.resolvingSymlinksInPath().standardizedFileURL
            guard candidate.path.hasPrefix(mountsRoot.path + "/") else { continue }
            if mountedPaths.contains(candidate.path) {
                guard unmountBrowseVolume(at: candidate.path) else {
                    allCleaned = false
                    continue
                }
            }
            guard let remainingPaths = mountedBrowseVolumePaths(), !remainingPaths.contains(candidate.path) else {
                allCleaned = false
                continue
            }
            do {
                try FileManager.default.removeItem(at: candidate)
            } catch {
                allCleaned = false
            }
        }
        return allCleaned
    }

    func hasGUIOwnedLocalJobs() -> Bool {
        guiOwnedProcessLock.lock()
        defer { guiOwnedProcessLock.unlock() }
        return !guiOwnedProcesses.isEmpty
    }

    func cancelGUIOwnedLocalJobs() {
        guiOwnedProcessLock.lock()
        let tasks = Array(guiOwnedProcesses.values)
        guiOwnedProcessLock.unlock()

        for task in tasks where task.isRunning {
            task.terminate()
            let pid = task.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
                guard task.isRunning, task.processIdentifier == pid else { return }
                _ = kill(pid_t(pid), SIGKILL)
            }
        }
    }

    private func registerGUIOwnedProcess(_ task: Process) {
        guiOwnedProcessLock.lock()
        guiOwnedProcesses[ObjectIdentifier(task)] = task
        guiOwnedProcessLock.unlock()
    }

    private func unregisterGUIOwnedProcess(_ task: Process) {
        guiOwnedProcessLock.lock()
        guiOwnedProcesses.removeValue(forKey: ObjectIdentifier(task))
        guiOwnedProcessLock.unlock()
    }

    func menuBackupControlState(lifecycleBusy: Bool) -> MenuBackupControlState {
        TargetPresentation.menuBackupControlState(
            snap: statusStore.snapshot,
            backupRequest: backupRequest,
            backupStopRequest: backupStopRequest,
            lifecycleBusy: lifecycleBusy,
            nowMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }

    func reportMenuQuickActionError(_ message: String) {
        appendLog("ERROR: menu quick action failed: \(message)")
        showToast(message, isError: true)
        menuQuickActionFailureHandler?(message)
    }

    func reportWindowActivationPolicyFailure(_ message: String) {
        appendLog("ERROR: window activation policy failed: \(message)")
        guard !didReportWindowActivationPolicyFailure else { return }
        didReportWindowActivationPolicyFailure = true
        showToast("\(message) (see ui.log)", isError: true)
    }

    private func presentPersistentWindow(_ window: NSWindow, id: String) {
        if let handler = persistentWindowPresentationHandler {
            handler(window, id)
            return
        }

        // Keep window actions usable during early app setup and in isolated model tests.
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
    }

    func beginDaemonShutdownPresentation() {
        DispatchQueue.main.async {
            self.shutdownPresentation = .stopping
        }
    }

    func finishDaemonShutdownPresentation(error: String?) {
        DispatchQueue.main.async {
            self.shutdownPresentation = error.map(ShutdownPresentation.failed)
        }
    }

    func restoreRuntimeResourcesAfterFailedDaemonShutdown() {
        withDaemonRuntimeLock {
            daemonRuntimeShutdownInProgress = false
            lastDaemonStartAttemptAt = nil
        }
        invalidateSnapshotBrowseRecovery()
        startStatusStaleTimer()
        ensureDaemonRunning()
        ensureStatusStreamRunning()
    }

    func refreshRuntimeAfterSnapshotAccessRegistration() {
        withDaemonRuntimeLock { lastDaemonStartAttemptAt = nil }
        invalidateSnapshotBrowseRecovery()
        ensureDaemonRunning()
        recoverSnapshotBrowseSessionsIfNeeded()
        ensureStatusStreamRunning()
    }

    func stopRuntimeResources(fullyStopDaemon: Bool) -> String? {
        // A queued recovery must not re-enable or restart the daemon once teardown has begun.
        withDaemonRuntimeLock {
            daemonRuntimeShutdownInProgress = true
            popoverRuntimeRecoveryInFlight = false
        }
        statusStreamReconnectWork?.cancel()
        statusStreamReconnectWork = nil
        daemonIpcRetryWork?.cancel()
        daemonIpcRetryWork = nil
        statusStaleTimer?.cancel()
        statusStaleTimer = nil
        statusPollTimer?.cancel()
        statusPollTimer = nil

        if let task = statusStreamTask, task.isRunning {
            task.terminate()
        }
        statusStreamTask = nil

        guard fullyStopDaemon else { return nil }
        cancelGUIOwnedLocalJobs()
        let nativeService = "gui/\(getuid())/com.ivan.televybackup.daemon"
        let homebrewService = "gui/\(getuid())/homebrew.mxcl.televybackupd"
        let managesLaunchAgent = !preferBundledDaemonForCurrentEnvironment()
        let service: String?
        if managesLaunchAgent && runCommandCapture(
            exe: "/bin/launchctl",
            args: ["print", nativeService],
            timeoutSeconds: 2
        ).status == 0 {
            service = nativeService
        } else if managesLaunchAgent && runCommandCapture(
            exe: "/bin/launchctl",
            args: ["print", homebrewService],
            timeoutSeconds: 2
        ).status == 0 {
            service = homebrewService
        } else {
            service = nil
        }
        let daemonStopEnvironment: [String: String]
        if service == homebrewService {
            guard let homebrewEnvironment = homebrewDaemonEnvironment() else {
                return "The Homebrew daemon service location could not be determined."
            }
            daemonStopEnvironment = homebrewEnvironment
        } else {
            daemonStopEnvironment = [:]
        }
        let disabledForShutdown: Bool
        if let service {
            let disabled = runCommandCapture(
                exe: "/bin/launchctl",
                args: ["print-disabled", "gui/\(getuid())"],
                timeoutSeconds: 2
            )
            let label = service.split(separator: "/").last.map(String.init) ?? ""
            let launchAgentWasDisabled = disabled.stdout.contains("\"\(label)\" => true")
            let disable = launchAgentWasDisabled
                ? nil
                : runCommandCapture(exe: "/bin/launchctl", args: ["disable", service], timeoutSeconds: 3)
            disabledForShutdown = disable?.status == 0
            if let disable, disable.status != 0 {
                appendLog("INFO: LaunchAgent not disabled: exit=\(disable.status)")
            }
        } else { disabledForShutdown = false }

        func restoreLaunchAgentIfNeeded() {
            guard disabledForShutdown, let service else { return }
            let enable = runCommandCapture(exe: "/bin/launchctl", args: ["enable", service], timeoutSeconds: 3)
            if enable.status != 0 {
                appendLog("WARN: LaunchAgent could not be re-enabled: exit=\(enable.status)")
            }
        }

        guard let cli = cliPath() else {
            restoreLaunchAgentIfNeeded()
            return "The bundled CLI is unavailable, so the daemon could not be stopped safely."
        }
        let result = runCommandCapture(
            exe: cli,
            args: ["daemon", "stop"],
            timeoutSeconds: 11,
            env: daemonStopEnvironment
        )
        var failure: String?
        if result.status != 0 {
            appendLog("ERROR: daemon stop failed: exit=\(result.status) reason=\(result.reason.rawValue)")
            failure = result.stderr.isEmpty
                ? "The daemon did not stop within 10 seconds."
                : result.stderr
        }

        if failure != nil {
            restoreLaunchAgentIfNeeded()
            return failure
        }

        if let service {
            let unload = runCommandCapture(exe: "/bin/launchctl", args: ["bootout", service], timeoutSeconds: 5)
            // daemon stop already unloads product-managed services. Treat a second bootout that
            // reports the service as absent as an idempotent success, while preserving failures
            // for real launchctl errors and Homebrew unloads that still need GUI ownership.
            if unload.status != 0 && !launchctlFailureIndicatesMissingService(unload) {
                appendLog("ERROR: LaunchAgent not unloaded: exit=\(unload.status)")
                restoreLaunchAgentIfNeeded()
                return unload.stderr.isEmpty
                    ? "The scheduled daemon service could not be unloaded."
                    : unload.stderr
            }
        }

        let runningDaemonTask = withDaemonRuntimeLock { daemonTask }
        if let task = runningDaemonTask, task.isRunning {
            task.terminate()
            let pid = task.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
                guard task.isRunning, task.processIdentifier == pid else { return }
                _ = kill(pid_t(pid), SIGKILL)
            }
        }
        withDaemonRuntimeLock { daemonTask = nil }
        stopLocalSnapshotAccessProcess()
        return nil
    }

    private struct RateSample {
        let at: Date
        let uploaded: Int64?
        let downloaded: Int64?
    }

    private enum PopoverSizing {
        static let maxHeight: CGFloat = PopoverAutoSize.maxHeight
        // Estimate used to reserve room for fixed "chrome" (header/network/titles) when deciding
        // how tall the Targets list area is allowed to grow before scrolling.
        static let chromeHeightEstimate: CGFloat = 240
        // Fallback-only estimate used before live layout metrics arrive.
        // Keep this aligned with `TargetRowView` visual density to avoid early under-sizing.
        static let rowHeight: CGFloat = 68
        static let listInsetTop: CGFloat = 10
        static let listInsetBottom: CGFloat = 16
        static let listInsetCompactTop: CGFloat = 0
        static let listInsetCompactBottom: CGFloat = 6
        static let emptyStateHeight: CGFloat = 276
    }

    init() {
        statusStore.onPublish = { [weak self] snapshot in
            self?.handlePublishedStatusSnapshot(snapshot)
        }
        startStatusStaleTimer()
        installUIDemoDataIfNeeded()
        if UIDemo.enabled, UIDemo.scene == "shutdown-waiting" {
            shutdownPresentation = .stopping
        }
    }

    private func installUIDemoDataIfNeeded() {
        guard UIDemo.isMainWindow else { return }
        if statusSnapshot == nil {
            let now = Date()
            let nowMs = Int64(now.timeIntervalSince1970 * 1000.0)
            let activeBatchId = "bch_demo_active"
            let pendingBatchId = "bch_demo_pending"
            let connectingQueued = UIDemo.scene == "main-window-target-connecting-queued"
            let runningNextQueued = UIDemo.scene == "main-window-target-running-next-queued"
            let snapshotFailure = UIDemo.scene == "main-window-target-snapshot-failure"

            statusSnapshot = StatusSnapshot(
                type: "status.snapshot",
                schemaVersion: 1,
                generatedAt: nowMs,
                // In UI demo mode we still pretend to be a live daemon snapshot, otherwise the
                // main window will intentionally render as Offline (by design).
                source: StatusSource(kind: "daemon", detail: UIDemo.scene),
                global: StatusGlobal(
                    up: StatusRate(bytesPerSecond: 3_200_000),
                    down: StatusRate(bytesPerSecond: 8_100_000),
                    upTotal: StatusCounter(bytes: 1_234_567_890),
                    downTotal: StatusCounter(bytes: 987_654_321),
                    uiUptimeSeconds: 42.0
                ),
                targets: [
                    StatusTarget(
                        targetId: "t_demo_a",
                        label: "photos",
                        sourcePath: "/Volumes/Demo/Photos",
                        endpointId: "ep_demo_a",
                        enabled: true,
                        state: snapshotFailure ? "failed" : "running",
                        runningSince: snapshotFailure ? nil : nowMs - 92_000,
                        up: StatusRate(bytesPerSecond: 3_200_000),
                        upTotal: StatusCounter(bytes: 1_234_567_890),
                        progress: StatusProgress(
                            phase: connectingQueued ? "connecting" : "upload",
                            sourceFilesTotal: connectingQueued ? nil : 10_000,
                            sourceBytesTotal: connectingQueued ? nil : 5_120_000_000,
                            filesTotal: connectingQueued ? nil : 10_000,
                            filesDone: connectingQueued ? nil : 3_210,
                            chunksTotal: nil,
                            chunksDone: nil,
                            bytesRead: connectingQueued ? nil : 2_432_000_000,
                            bytesUploaded: connectingQueued ? nil : 1_700_000_000,
                            bytesDownloaded: nil,
                            bytesDeduped: connectingQueued ? nil : 11_800_000
                        ),
                        lastRun: StatusTargetRunSummary(
                            runId: "r_demo_backup",
                            kind: "backup",
                            snapshotId: "s_demo_001",
                            finishedAt: "2026-02-01T06:12:00Z",
                            durationSeconds: 723.4,
                            status: snapshotFailure ? "failed" : "succeeded",
                            errorCode: snapshotFailure ? "snapshot.acquire_failed" : nil,
                            errorReason: snapshotFailure ? "protocol_mismatch" : nil,
                            filesIndexed: 12_345,
                            bytesUploaded: 1_835_239_424,
                            bytesDeduped: 12_345_678
                        ),
                        backupQueue: StatusBackupQueue(
                            activeBatchId: snapshotFailure ? nil : activeBatchId,
                            pendingBatchId: runningNextQueued ? pendingBatchId : nil
                        )
                    ),
                    StatusTarget(
                        targetId: "t_demo_b",
                        label: "docs",
                        sourcePath: "/Volumes/Demo/Documents",
                        endpointId: "ep_demo_a",
                        enabled: true,
                        state: "idle",
                        runningSince: nil,
                        up: StatusRate(bytesPerSecond: nil),
                        upTotal: StatusCounter(bytes: 98_765_432),
                        progress: nil,
                        lastRun: StatusTargetRunSummary(
                            runId: "r_demo_verify",
                            kind: "verify",
                            snapshotId: "s_demo_001",
                            finishedAt: "2026-02-01T06:25:00Z",
                            durationSeconds: 152.0,
                            status: "failed",
                            errorCode: "config.invalid",
                            filesIndexed: 234,
                            bytesUploaded: 0,
                            bytesDeduped: 0
                        ),
                        backupQueue: StatusBackupQueue(
                            activeBatchId: activeBatchId,
                            pendingBatchId: nil
                        )
                    ),
                    StatusTarget(
                        targetId: "t_demo_c",
                        label: "music",
                        sourcePath: "/Volumes/Demo/Music",
                        endpointId: "ep_demo_b",
                        enabled: false,
                        state: "idle",
                        runningSince: nil,
                        up: StatusRate(bytesPerSecond: nil),
                        upTotal: StatusCounter(bytes: 0),
                        progress: nil,
                        lastRun: nil
                    ),
                ]
            )
            statusStore.ingest(statusSnapshot!, receivedAt: now)

            if UIDemo.scene == "main-window-target-starting" {
                backupRequest = BackupRequestPresentation(
                    targetIds: ["t_demo_a", "t_demo_b"],
                    batchId: nil,
                    phase: .starting,
                    startedAt: now
                )
            }
        }

        if runHistory.isEmpty {
            let logDir = logDirURL()
            runHistory = [
                RunLogSummary(
                    id: "r_demo_backup",
                    runId: "r_demo_backup",
                    kind: "backup",
                    targetId: "t_demo_a",
                    endpointId: "ep_demo_a",
                    sourcePath: "/Volumes/Demo/Photos",
                    snapshotId: "s_demo_001",
                    status: UIDemo.scene == "main-window-target-snapshot-failure" ? "failed" : "succeeded",
                    errorCode: UIDemo.scene == "main-window-target-snapshot-failure" ? "snapshot.acquire_failed" : nil,
                    durationSeconds: 723.4,
                    startedAt: Date(timeIntervalSince1970: 1_706_000_000),
                    finishedAt: Date(timeIntervalSince1970: 1_706_000_723),
                    logURL: logDir.appendingPathComponent("demo-backup.ndjson"),
                    bytesUploaded: 1_835_239_424,
                    bytesDeduped: 12_345_678,
                    bytesWritten: nil,
                    bytesChecked: nil,
                    filesRestored: nil,
                    chunksDownloaded: nil,
                    chunksChecked: nil,
                    ignoreRuleFiles: 1,
                    ignoreInvalidRules: 0,
                    errorReason: UIDemo.scene == "main-window-target-snapshot-failure" ? "protocol_mismatch" : nil
                ),
                RunLogSummary(
                    id: "r_demo_verify",
                    runId: "r_demo_verify",
                    kind: "verify",
                    targetId: "t_demo_b",
                    endpointId: "ep_demo_a",
                    sourcePath: "/Volumes/Demo/Documents",
                    snapshotId: "s_demo_001",
                    status: "failed",
                    errorCode: "config.invalid",
                    durationSeconds: 5.2,
                    startedAt: Date(timeIntervalSince1970: 1_706_000_900),
                    finishedAt: Date(timeIntervalSince1970: 1_706_000_905),
                    logURL: logDir.appendingPathComponent("demo-verify.ndjson"),
                    bytesUploaded: 0,
                    bytesDeduped: 0,
                    bytesWritten: nil,
                    bytesChecked: 0,
                    filesRestored: nil,
                    chunksDownloaded: nil,
                    chunksChecked: 0,
                    ignoreRuleFiles: nil,
                    ignoreInvalidRules: nil
                ),
                RunLogSummary(
                    id: "r_demo_unknown",
                    runId: "r_demo_unknown",
                    kind: "restore",
                    targetId: nil,
                    endpointId: "ep_demo_a",
                    sourcePath: nil,
                    snapshotId: "s_demo_000",
                    status: "succeeded",
                    errorCode: nil,
                    durationSeconds: 61.0,
                    startedAt: Date(timeIntervalSince1970: 1_706_000_100),
                    finishedAt: Date(timeIntervalSince1970: 1_706_000_161),
                    logURL: logDir.appendingPathComponent("demo-restore.ndjson"),
                    bytesUploaded: nil,
                    bytesDeduped: nil,
                    bytesWritten: 123_456_789,
                    bytesChecked: nil,
                    filesRestored: 42,
                    chunksDownloaded: 128,
                    chunksChecked: nil,
                    ignoreRuleFiles: nil,
                    ignoreInvalidRules: nil
                ),
            ]
        }
    }

    private enum LegacyConfigWriteError: LocalizedError {
        case v2ConfigDetected

        var errorDescription: String? {
            switch self {
            case .v2ConfigDetected:
                return "This app view uses legacy settings. Open Settings (v2) to edit targets/endpoints."
            }
        }
    }

    private struct LaunchOverrides {
        var disableKeychain: Bool = false
        var enableKeychain: Bool = false
        var dataDir: String? = nil
        var configDir: String? = nil
        var openSettingsOnLaunch: Bool = false
        var openMainWindowOnLaunch: Bool = false

        static func parse(_ args: [String]) -> LaunchOverrides {
            var out = LaunchOverrides()
            var i = 1
            while i < args.count {
                switch args[i] {
                case "--disable-keychain":
                    out.disableKeychain = true
                case "--enable-keychain":
                    out.enableKeychain = true
                case "--open-settings":
                    out.openSettingsOnLaunch = true
                case "--open-main-window":
                    out.openMainWindowOnLaunch = true
                case "--data-dir":
                    if i + 1 < args.count { out.dataDir = args[i + 1]; i += 1 }
                case "--config-dir":
                    if i + 1 < args.count { out.configDir = args[i + 1]; i += 1 }
                default:
                    break
                }
                i += 1
            }
            return out
        }
    }

    func openSettingsOnLaunchOverrideEnabled() -> Bool {
        launchOverrides.openSettingsOnLaunch
    }

    func openMainWindowOnLaunchOverrideEnabled() -> Bool {
        launchOverrides.openMainWindowOnLaunch
    }

    func defaultConfigDir() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library")
            .appendingPathComponent("Application Support")
            .appendingPathComponent(isDevAppVariant() ? "TelevyBackup Dev" : "TelevyBackup")
    }

    func defaultDataDir() -> URL {
        // Keep macOS defaults consistent with docs: data/logs live under Application Support.
        defaultConfigDir()
    }

    private func uiDemoSandboxRootDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("TelevyBackup-ui-demo", isDirectory: true)
            .appendingPathComponent(isDevAppVariant() ? "dev" : "release", isDirectory: true)
            .appendingPathComponent(uiDemoSandboxRunID, isDirectory: true)
    }

    private func uiDemoSandboxConfigDirURL() -> URL {
        uiDemoSandboxRootDir().appendingPathComponent("config", isDirectory: true)
    }

    private func uiDemoSandboxDataDirURL() -> URL {
        uiDemoSandboxRootDir().appendingPathComponent("data", isDirectory: true)
    }

    func isKeychainDisabled() -> Bool {
        effectiveDisableKeychain()
    }

    private func effectiveDisableKeychain() -> Bool {
        if launchOverrides.disableKeychain { return true }
        if launchOverrides.enableKeychain { return false }
        if let v = ProcessInfo.processInfo.environment["TELEVYBACKUP_DISABLE_KEYCHAIN"], !v.isEmpty {
            if v == "1" { return true }
            if v == "0" { return false }
        }
        return isDevAppVariant()
    }

    private func effectiveConfigDirURL() -> URL {
        if let p = launchOverrides.configDir, !p.isEmpty { return URL(fileURLWithPath: p) }
        if let env = ProcessInfo.processInfo.environment["TELEVYBACKUP_CONFIG_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        if ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_DEMO"] == "1" {
            return uiDemoSandboxConfigDirURL()
        }
        return defaultConfigDir()
    }

    private func effectiveDataDirURL() -> URL {
        if let p = launchOverrides.dataDir, !p.isEmpty { return URL(fileURLWithPath: p) }
        if let env = ProcessInfo.processInfo.environment["TELEVYBACKUP_DATA_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        if ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_DEMO"] == "1" {
            return uiDemoSandboxDataDirURL()
        }
        return defaultDataDir()
    }

    private var usesProductionSnapshotAccessConfiguration: Bool {
#if TELEVYBACKUP_TESTING
        if let testingUsesProductionSnapshotAccessConfiguration {
            return testingUsesProductionSnapshotAccessConfiguration
        }
#endif
        guard !isDevAppVariant(), !effectiveDisableKeychain() else { return false }
        return effectiveConfigDirURL().standardizedFileURL == defaultConfigDir().standardizedFileURL
            && effectiveDataDirURL().standardizedFileURL == defaultDataDir().standardizedFileURL
    }

    private var isProductionAppVariant: Bool {
#if TELEVYBACKUP_TESTING
        if let testingIsProductionAppVariant {
            return testingIsProductionAppVariant
        }
#endif
        return Bundle.main.bundleIdentifier == "com.ivan.televybackup"
    }

    private var shouldUseEmbeddedSnapshotAccessAgent: Bool {
        usesProductionSnapshotAccessConfiguration
            && isProductionAppVariant
            && !isAdHocSignedMainApp
    }

    // Release builds are ad-hoc signed. Under the no-Developer-ID release
    // constraint, the official path cannot depend on SMAppService, so it uses
    // launchctl with the canonical installed-app LaunchAgent plist.
    private var isAdHocSignedMainApp: Bool {
        let result = runCommandCapture(
            exe: "/usr/bin/codesign",
            args: ["-dv", "--verbose=4", Bundle.main.bundleURL.path],
            timeoutSeconds: 3,
            applyProductEnvironment: false
        )
        let output = result.stdout + result.stderr
        return output.contains("Signature=adhoc") || !output.contains("Authority=")
    }

    private func embeddedSnapshotAccessAppPath() -> String {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents")
            .appendingPathComponent("Library")
            .appendingPathComponent("LoginItems")
            .appendingPathComponent("TelevyBackup Snapshot Access.app")
            .path
    }

    private func embeddedSnapshotAccessAgentPlistPath() -> String {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents")
            .appendingPathComponent("Library")
            .appendingPathComponent("LaunchAgents")
            .appendingPathComponent("com.ivan.televybackup.snapshot-access.plist")
            .path
    }

    private func stagedSnapshotAccessAgentPlistURL() -> URL {
        effectiveDataDirURL()
            .appendingPathComponent("snapshot-access", isDirectory: true)
            .appendingPathComponent("com.ivan.televybackup.snapshot-access.plist")
    }

    private var embeddedSnapshotAccessLaunchdService: String {
        "gui/\(getuid())/com.ivan.televybackup.snapshot-access"
    }

    private func launchctlFailure(_ result: (stdout: String, stderr: String, status: Int32, reason: Process.TerminationReason)) -> String {
        let output = (result.stderr.isEmpty ? result.stdout : result.stderr)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return output.isEmpty ? "launchctl operation failed with status \(result.status)" : output
    }

    private func registerEmbeddedSnapshotAccessAgent(completion: @escaping (Bool, String?) -> Void) {
        let bundlePlist = URL(fileURLWithPath: embeddedSnapshotAccessAgentPlistPath())
        guard FileManager.default.fileExists(atPath: bundlePlist.path),
              let executable = embeddedSnapshotAccessExecutablePath(), let cli = cliPath() else {
            completion(false, "Embedded Snapshot Access LaunchAgent is unavailable")
            return
        }
        let config = effectiveConfigDirURL().path
        let data = effectiveDataDirURL().path
        let appPath = embeddedSnapshotAccessAppPath()
        let plistPath = stagedSnapshotAccessAgentPlistURL()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try SnapshotAccessLaunchAgent.stagePlist(source: bundlePlist, destination: plistPath)
                try SnapshotAccessLaunchAgent.register(
                    service: self.embeddedSnapshotAccessLaunchdService,
                    domain: "gui/\(getuid())",
                    plistPath: plistPath.path,
                    executablePath: executable,
                    run: { args in
                        let result = self.runCommandCapture(exe: "/bin/launchctl", args: args, timeoutSeconds: 5)
                        return .init(status: result.status, output: result.stdout + result.stderr)
                    },
                    isCurrent: { SnapshotAccessRuntimeIdentity.isCurrent(pid: $0, appPath: appPath) },
                    prepareRestart: { try self.prepareSnapshotAccessRestart(cli: cli, config: config, data: data) }
                )
                DispatchQueue.main.async { completion(true, nil) }
            } catch {
                DispatchQueue.main.async { completion(false, error.localizedDescription) }
            }
        }
    }

    private func prepareSnapshotAccessRestart(cli: String, config: String, data: String) throws {
        let stop = runCommandCapture(
            exe: cli,
            args: ["--json", "--config-dir", config, "--data-dir", data, "daemon", "stop"],
            timeoutSeconds: 20
        )
        guard stop.status == 0 else {
            throw SnapshotAccessLaunchAgent.Failure(message: "The daemon must be stopped before Snapshot Access can be refreshed")
        }
        let probe = runCommandCapture(
            exe: cli,
            args: ["--json", "--config-dir", config, "--data-dir", data, "snapshot-access", "status"],
            timeoutSeconds: 8
        )
        guard probe.status == 0,
              let status = try? JSONDecoder().decode(SnapshotAccessRestartStatus.self, from: Data(probe.stdout.utf8)) else {
            throw SnapshotAccessLaunchAgent.Failure(message: "Snapshot Access lease state could not be verified; it was not restarted")
        }
        try status.requireIdle()
    }

    private func unregisterEmbeddedSnapshotAccessAgent() -> String? {
        let result = runCommandCapture(
            exe: "/bin/launchctl",
            args: ["bootout", embeddedSnapshotAccessLaunchdService],
            timeoutSeconds: 5
        )
        if result.status == 0 || launchctlFailureIndicatesMissingService(result) {
            try? FileManager.default.removeItem(at: stagedSnapshotAccessAgentPlistURL())
            return nil
        }
        return launchctlFailure(result)
    }

    private func launchctlFailureIndicatesMissingService(
        _ result: (stdout: String, stderr: String, status: Int32, reason: Process.TerminationReason)
    ) -> Bool {
        let message = launchctlFailure(result).lowercased()
        return message.contains("could not find service")
            || message.contains("service not found")
            || message.contains("no such process")
            || message.contains("unknown service")
    }

    private func embeddedSnapshotAccessAgentNeedsRefresh() -> Bool {
        let result = runCommandCapture(
            exe: "/bin/launchctl",
            args: ["print", embeddedSnapshotAccessLaunchdService],
            timeoutSeconds: 5
        )
        guard result.status == 0 else { return false }
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.ivan.televybackup"
        let bundleVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
        return SnapshotAccessLaunchdState.needsRefresh(
            output: result.stdout + result.stderr,
            expectedBundleIdentifier: bundleIdentifier,
            expectedBundleVersion: bundleVersion
        )
    }

    private func embeddedSnapshotAccessExecutablePath() -> String? {
        let path = URL(fileURLWithPath: embeddedSnapshotAccessAppPath())
            .appendingPathComponent("Contents")
            .appendingPathComponent("MacOS")
            .appendingPathComponent("televybackup-snapshot-access")
            .path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    private func embeddedSnapshotAccessComponentVersion() -> String? {
        Bundle(path: embeddedSnapshotAccessAppPath())?
            .object(forInfoDictionaryKey: "TelevyBackupComponentVersion") as? String
    }

    private func localSnapshotAccessIsCurrent(
        cli: String,
        config: String,
        data: String,
        expectedPath: String,
        expectedVersion: String
    ) -> (isCurrent: Bool, message: String?) {
        let result = runCommandCapture(
            exe: cli,
            args: ["--json", "--config-dir", config, "--data-dir", data, "snapshot-access", "status"],
            timeoutSeconds: 8
        )
        let output = result.stdout.isEmpty ? result.stderr : result.stdout
        guard result.status == 0,
              let status = try? JSONDecoder().decode(LocalSnapshotAccessStatus.self, from: Data(output.utf8)) else {
            return (false, "Snapshot Access status could not be verified")
        }
        guard status.serviceReachable else {
            return (false, "Snapshot Access service is not reachable")
        }
        let actualPath = status.accessAppPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        let normalizedExpectedPath = URL(fileURLWithPath: expectedPath).standardizedFileURL.path
        guard actualPath == normalizedExpectedPath else {
            return (false, "Snapshot Access socket is owned by another helper")
        }
        guard status.accessAppVersion == expectedVersion else {
            return (false, "Snapshot Access helper version is incompatible")
        }
        if usesProductionSnapshotAccessConfiguration && isProductionAppVariant {
            let job = runCommandCapture(exe: "/bin/launchctl", args: ["print", embeddedSnapshotAccessLaunchdService], timeoutSeconds: 5)
            guard job.status == 0, let pid = SnapshotAccessLaunchdState.pid(output: job.stdout),
                  SnapshotAccessRuntimeIdentity.isCurrent(pid: pid, appPath: expectedPath) else {
                return (false, "Snapshot Access is still running an outdated or unverifiable helper")
            }
        }
        return (true, nil)
    }

    private func ensureLocalSnapshotAccessProcess(completion: @escaping (Bool, String?) -> Void) {
        guard let executable = embeddedSnapshotAccessExecutablePath() else {
            completion(false, "Embedded Snapshot Access helper is unavailable")
            return
        }
        guard let cli = cliPath(), let expectedVersion = embeddedSnapshotAccessComponentVersion() else {
            completion(false, "Embedded Snapshot Access identity metadata is unavailable")
            return
        }
        let dataDir = effectiveDataDirURL()
        let configDir = effectiveConfigDirURL()
        let socketPath = dataDir.appendingPathComponent("snapshot-access/access.sock").path
        let expectedPath = embeddedSnapshotAccessAppPath()
        if let task = snapshotAccessTask, task.isRunning {
            DispatchQueue.global(qos: .utility).async {
                let state = self.localSnapshotAccessIsCurrent(
                    cli: cli,
                    config: configDir.path,
                    data: dataDir.path,
                    expectedPath: expectedPath,
                    expectedVersion: expectedVersion
                )
                DispatchQueue.main.async { completion(state.isCurrent, state.message) }
            }
            return
        }
        if isUnixSocketConnectable(socketPath) {
            DispatchQueue.global(qos: .utility).async {
                let state = self.localSnapshotAccessIsCurrent(
                    cli: cli,
                    config: configDir.path,
                    data: dataDir.path,
                    expectedPath: expectedPath,
                    expectedVersion: expectedVersion
                )
                DispatchQueue.main.async { completion(state.isCurrent, state.message) }
            }
            return
        }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.currentDirectoryURL = URL(fileURLWithPath: executable).deletingLastPathComponent()
        var environment = televybackupToolEnv()
        environment["TELEVYBACKUP_SNAPSHOT_SOCKET"] = socketPath
        environment["TELEVYBACKUP_SNAPSHOT_JOURNAL"] = dataDir
            .appendingPathComponent("snapshot-access/journal.sqlite")
            .path
        task.environment = environment
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self, self.snapshotAccessTask === process else { return }
                self.snapshotAccessTask = nil
                self.appendLog("WARN: local Snapshot Access helper exited with status \(process.terminationStatus)")
            }
        }

        do {
            try task.run()
            snapshotAccessTask = task
        } catch {
            completion(false, "Snapshot Access helper could not be started: \(error.localizedDescription)")
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak task] in
            guard let self else { return }
            let ready = self.waitForUnixSocket(socketPath, timeoutSeconds: 5)
            let stillRunning = task?.isRunning ?? false
            let state = ready && stillRunning
                ? self.localSnapshotAccessIsCurrent(
                    cli: cli,
                    config: configDir.path,
                    data: dataDir.path,
                    expectedPath: expectedPath,
                    expectedVersion: expectedVersion
                )
                : (isCurrent: false, message: Optional("Snapshot Access helper did not become ready"))
            DispatchQueue.main.async {
                if state.isCurrent {
                    completion(true, nil)
                } else {
                    completion(false, state.message ?? "Snapshot Access helper identity could not be verified")
                }
            }
        }
    }

    private func waitForUnixSocket(_ path: String, timeoutSeconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if isUnixSocketConnectable(path) { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return isUnixSocketConnectable(path)
    }

    private func waitForUnixSocketToClose(_ path: String, timeoutSeconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if !isUnixSocketConnectable(path) { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return !isUnixSocketConnectable(path)
    }

    private func stopLocalSnapshotAccessProcess() {
        guard let task = snapshotAccessTask else { return }
        snapshotAccessTask = nil
        guard task.isRunning else { return }
        task.terminate()
        let pid = task.processIdentifier
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            guard task.isRunning, task.processIdentifier == pid else { return }
            _ = kill(pid_t(pid), SIGKILL)
        }
    }

    func controlSocketPath() -> String {
        effectiveDataDirURL()
            .appendingPathComponent("ipc")
            .appendingPathComponent("control.sock")
            .path
    }

    private func bundledMacOSDirURL() -> URL {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents")
            .appendingPathComponent("MacOS")
    }

    private func televybackupToolEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["TELEVYBACKUP_CONFIG_DIR"] = effectiveConfigDirURL().path
        env["TELEVYBACKUP_DATA_DIR"] = effectiveDataDirURL().path
        let bundledBinDir = bundledMacOSDirURL().path
        if let currentPath = env["PATH"], !currentPath.isEmpty {
            if !currentPath.split(separator: ":").contains(Substring(bundledBinDir)) {
                env["PATH"] = "\(bundledBinDir):\(currentPath)"
            }
        } else {
            env["PATH"] = bundledBinDir
        }
        let disableKeychain = effectiveDisableKeychain()
        if disableKeychain {
            env["TELEVYBACKUP_DISABLE_KEYCHAIN"] = "1"
        } else {
            env.removeValue(forKey: "TELEVYBACKUP_DISABLE_KEYCHAIN")
        }
        if usesProductionSnapshotAccessConfiguration && isProductionAppVariant {
            env["TELEVYBACKUP_SNAPSHOT_ACCESS_MANAGER"] = shouldUseEmbeddedSnapshotAccessAgent
                ? "smappservice"
                : "launchctl-embedded"
        } else {
            env.removeValue(forKey: "TELEVYBACKUP_SNAPSHOT_ACCESS_MANAGER")
        }
        return env
    }

    private func statusJsonURL() -> URL {
        effectiveDataDirURL()
            .appendingPathComponent("status")
            .appendingPathComponent("status.json")
    }

    func logDirURL() -> URL {
        if let env = ProcessInfo.processInfo.environment["TELEVYBACKUP_LOG_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        return effectiveDataDirURL().appendingPathComponent("logs")
    }

    func configTomlPath() -> URL {
        effectiveConfigDirURL().appendingPathComponent("config.toml")
    }

    func cliPath() -> String? {
        let bundledInMacOS = Bundle.main.bundleURL
            .appendingPathComponent("Contents")
            .appendingPathComponent("MacOS")
            .appendingPathComponent("televybackup-cli")
        if FileManager.default.isExecutableFile(atPath: bundledInMacOS.path) {
            return bundledInMacOS.path
        }
        if let url = Bundle.main.url(forResource: "televybackup", withExtension: nil) {
            return url.path
        }
        if let p = ProcessInfo.processInfo.environment["TELEVYBACKUP_CLI_PATH"], !p.isEmpty {
            return p
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        task.arguments = ["televybackup"]
        let pipe = Pipe()
        task.standardOutput = pipe
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return out.isEmpty ? nil : out
        } catch {
            return nil
        }
    }

    func fetchManagedServiceStatus(completion: @escaping (ManagedServiceStatus?, String?) -> Void) {
        guard let cli = cliPath() else {
            DispatchQueue.main.async { completion(nil, "CLI is unavailable in this app bundle") }
            return
        }
        let config = configTomlPath().deletingLastPathComponent().path
        let data = guiControlDataDirURL().path
        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.runCommandCapture(exe: cli, args: ["--json", "--config-dir", config, "--data-dir", data, "daemon", "service-status"], timeoutSeconds: 5)
            let output = result.stdout.isEmpty ? result.stderr : result.stdout
            let status = try? JSONDecoder().decode(ManagedServiceStatus.self, from: Data(output.utf8))
            let error = status == nil ? output.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300).description : nil
            DispatchQueue.main.async { completion(status, error) }
        }
    }

    func performManagedServiceAction(_ action: String, replace: Bool = false, completion: @escaping (Bool, String?) -> Void) {
        guard ["install-service", "uninstall-service"].contains(action) else {
            completion(false, "Unsupported service operation")
            return
        }
        guard let cli = cliPath() else {
            DispatchQueue.main.async { completion(false, "CLI is unavailable in this app bundle") }
            return
        }
        let config = configTomlPath().deletingLastPathComponent().path
        let data = guiControlDataDirURL().path
        DispatchQueue.global(qos: .userInitiated).async {
            var args = ["--json", "--config-dir", config, "--data-dir", data, "daemon", action]
            if replace { args.append("--replace") }
            let result = self.runCommandCapture(exe: cli, args: args, timeoutSeconds: 20)
            let output = (result.stderr.isEmpty ? result.stdout : result.stderr)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(300).description
            DispatchQueue.main.async { completion(result.status == 0, result.status == 0 ? nil : output) }
        }
    }

    private var requiresSnapshotAccessRegistrationBarrier: Bool {
        usesProductionSnapshotAccessConfiguration
    }

    // The migration commands only prepare/commit the data contract. The
    // production ad-hoc path registers the embedded LaunchAgent with launchctl;
    // signed builds may use SMAppService. Keep one shared barrier so every GUI
    // entry point observes the same migration result.
    func ensureSnapshotAccessRegistration(completion: @escaping (Bool, String?) -> Void) {
        guard requiresSnapshotAccessRegistrationBarrier else {
            performSnapshotAccessRegistration(completion: completion)
            return
        }
        if snapshotAccessRegistrationReady {
            completion(true, nil)
            return
        }
        snapshotAccessRegistrationWaiters.append(completion)
        let shouldStart = withDaemonRuntimeLock { () -> Bool in
            if snapshotAccessRegistrationInFlight { return false }
            snapshotAccessRegistrationInFlight = true
            return true
        }
        guard shouldStart else { return }
        performSnapshotAccessRegistration { [weak self] success, error in
            guard let self else { return }
            self.withDaemonRuntimeLock { self.snapshotAccessRegistrationInFlight = false }
            if success {
                self.snapshotAccessRegistrationReady = true
            }
            let waiters = self.snapshotAccessRegistrationWaiters
            self.snapshotAccessRegistrationWaiters.removeAll()
            waiters.forEach { $0(success, error) }
        }
    }

    private func waitForEmbeddedSnapshotAccess(
        cli: String,
        config: String,
        data: String,
        expectedPath: String,
        expectedVersion: String,
        attempt: Int,
        completion: @escaping (Bool, String?) -> Void
    ) {
        DispatchQueue.global(qos: .utility).async {
            let state = self.localSnapshotAccessIsCurrent(
                cli: cli,
                config: config,
                data: data,
                expectedPath: expectedPath,
                expectedVersion: expectedVersion
            )
            DispatchQueue.main.async {
                if state.isCurrent {
                    completion(true, nil)
                    return
                }
                guard attempt < 10 else {
                    completion(false, state.message ?? "Snapshot Access helper identity could not be verified")
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.waitForEmbeddedSnapshotAccess(
                        cli: cli,
                        config: config,
                        data: data,
                        expectedPath: expectedPath,
                        expectedVersion: expectedVersion,
                        attempt: attempt + 1,
                        completion: completion
                    )
                }
            }
        }
    }

    private func snapshotAccessRegistrationIsCommitted(cli: String, config: String, data: String) -> Bool {
        let result = runCommandCapture(
            exe: cli,
            args: ["--json", "--config-dir", config, "--data-dir", data, "snapshot-access", "status"],
            timeoutSeconds: 8
        )
        guard result.status == 0,
              let payload = try? JSONSerialization.jsonObject(
                  with: Data(result.stdout.utf8)
              ) as? [String: Any],
              payload["migrationState"] as? String == "ready" else {
            return false
        }
        let expectedPath = URL(fileURLWithPath: embeddedSnapshotAccessAppPath()).standardizedFileURL.path
        let actualPath = (payload["accessAppPath"] as? String)
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        guard actualPath == expectedPath else { return false }
        let legacyPlist = ProcessInfo.processInfo.environment["TELEVYBACKUP_SNAPSHOT_ACCESS_PLIST"]
            ?? (NSHomeDirectory() + "/Library/LaunchAgents/com.ivan.televybackup.snapshot-access.plist")
        return !FileManager.default.fileExists(atPath: legacyPlist)
    }

    private func performSnapshotAccessRegistration(completion: @escaping (Bool, String?) -> Void) {
        guard !UIDemo.enabled else {
            completion(true, nil)
            return
        }
        guard shouldUseEmbeddedSnapshotAccessAgent else {
            if usesProductionSnapshotAccessConfiguration && isProductionAppVariant {
                performLaunchctlSnapshotAccessRegistration(completion: completion)
            } else {
                ensureLocalSnapshotAccessProcess(completion: completion)
            }
            return
        }
        guard let cli = cliPath() else {
            DispatchQueue.main.async { completion(false, "CLI is unavailable in this app bundle") }
            return
        }
        let config = effectiveConfigDirURL().path
        let data = effectiveDataDirURL().path
        let expectedPath = embeddedSnapshotAccessAppPath()
        guard let expectedVersion = embeddedSnapshotAccessComponentVersion() else {
            completion(false, "Snapshot Access embedded component version is unavailable")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            // An old daemon can still hold the legacy helper open even when its
            // lease probe was empty. Stop it before changing the helper owner.
            if !self.snapshotAccessRegistrationIsCommitted(cli: cli, config: config, data: data)
                || self.embeddedSnapshotAccessAgentNeedsRefresh()
            {
                let stop = self.runCommandCapture(
                    exe: cli,
                    args: ["--json", "--config-dir", config, "--data-dir", data, "daemon", "stop"],
                    timeoutSeconds: 20
                )
                guard stop.status == 0 else {
                    let output = (stop.stderr.isEmpty ? stop.stdout : stop.stderr)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .prefix(400).description
                    DispatchQueue.main.async {
                        completion(false, output.isEmpty ? "The daemon must be stopped before Snapshot Access migration" : output)
                    }
                    return
                }
            }
            let prepare = self.runCommandCapture(
                exe: cli,
                args: ["--json", "--config-dir", config, "--data-dir", data, "snapshot-access", "prepare-migration"],
                timeoutSeconds: 20
            )
            guard prepare.status == 0 else {
                let output = (prepare.stderr.isEmpty ? prepare.stdout : prepare.stderr)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(400).description
                DispatchQueue.main.async { completion(false, output.isEmpty ? "Snapshot Access migration could not be prepared" : output) }
                return
            }
            let prepareState = try? JSONDecoder().decode(
                SnapshotAccessMigrationPrepareResult.self,
                from: Data(prepare.stdout.utf8)
            )
            DispatchQueue.main.async {
                let agent = SMAppService.agent(plistName: "com.ivan.televybackup.snapshot-access.plist")
                guard let prepareState else {
                    self.finishSnapshotAccessMigration(
                        cli: cli,
                        config: config,
                        data: data,
                        migrationId: nil,
                        migrationOwner: nil,
                        agent: agent,
                        success: false,
                        message: "Snapshot Access migration returned an invalid transaction record",
                        completion: completion
                    )
                    return
                }
                if !prepareState.prepared {
                    guard prepareState.migrationState == "ready" else {
                        self.finishSnapshotAccessMigration(
                            cli: cli,
                            config: config,
                            data: data,
                            migrationId: nil,
                            migrationOwner: nil,
                            agent: agent,
                            success: false,
                            message: "Snapshot Access migration is still pending",
                            completion: completion
                        )
                        return
                    }
                    do {
                        if agent.status != .enabled {
                            try agent.register()
                        }
                        self.waitForEmbeddedSnapshotAccess(
                            cli: cli,
                            config: config,
                            data: data,
                            expectedPath: expectedPath,
                            expectedVersion: expectedVersion,
                            attempt: 0,
                            completion: completion
                        )
                    } catch {
                        completion(false, error.localizedDescription)
                    }
                    return
                }
                guard prepareState.migrationState == "pending" else {
                    self.finishSnapshotAccessMigration(
                        cli: cli,
                        config: config,
                        data: data,
                        migrationId: nil,
                        migrationOwner: nil,
                        agent: agent,
                        success: false,
                        message: "Snapshot Access migration returned an invalid state",
                        completion: completion
                    )
                    return
                }
                guard let migrationId = prepareState.migrationId, !migrationId.isEmpty,
                      let migrationOwner = prepareState.migrationOwner, !migrationOwner.isEmpty else {
                    self.finishSnapshotAccessMigration(
                        cli: cli,
                        config: config,
                        data: data,
                        migrationId: nil,
                        migrationOwner: nil,
                        agent: agent,
                        success: false,
                        message: "Snapshot Access migration returned no transaction id",
                        completion: completion
                    )
                    return
                }
                do {
                    if agent.status != .enabled {
                        try agent.register()
                    }
                    self.commitSnapshotAccessRegistration(
                        cli: cli,
                        config: config,
                        data: data,
                        migrationId: migrationId,
                        migrationOwner: migrationOwner,
                        agent: agent,
                        attempt: 0,
                        completion: completion
                    )
                } catch {
                    self.finishSnapshotAccessMigration(
                        cli: cli,
                        config: config,
                        data: data,
                        migrationId: migrationId,
                        migrationOwner: migrationOwner,
                        agent: agent,
                        success: false,
                        message: error.localizedDescription,
                        completion: completion
                    )
                }
            }
        }
    }

    private func performLaunchctlSnapshotAccessRegistration(completion: @escaping (Bool, String?) -> Void) {
        guard let cli = cliPath() else {
            DispatchQueue.main.async { completion(false, "CLI is unavailable in this app bundle") }
            return
        }
        let config = effectiveConfigDirURL().path
        let data = effectiveDataDirURL().path
        let expectedPath = embeddedSnapshotAccessAppPath()
        guard let expectedVersion = embeddedSnapshotAccessComponentVersion() else {
            completion(false, "Snapshot Access embedded component version is unavailable")
            return
        }
        let socketPath = URL(fileURLWithPath: data)
            .appendingPathComponent("snapshot-access/access.sock")
            .path

        DispatchQueue.global(qos: .userInitiated).async {
            if !self.snapshotAccessRegistrationIsCommitted(cli: cli, config: config, data: data) {
                let stop = self.runCommandCapture(
                    exe: cli,
                    args: ["--json", "--config-dir", config, "--data-dir", data, "daemon", "stop"],
                    timeoutSeconds: 20
                )
                guard stop.status == 0 else {
                    let output = (stop.stderr.isEmpty ? stop.stdout : stop.stderr)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .prefix(400).description
                    DispatchQueue.main.async {
                        completion(false, output.isEmpty ? "The daemon must be stopped before Snapshot Access migration" : output)
                    }
                    return
                }
            }

            let prepare = self.runCommandCapture(
                exe: cli,
                args: ["--json", "--config-dir", config, "--data-dir", data, "snapshot-access", "prepare-migration"],
                timeoutSeconds: 20
            )
            guard prepare.status == 0,
                  let state = try? JSONDecoder().decode(
                      SnapshotAccessMigrationPrepareResult.self,
                      from: Data(prepare.stdout.utf8)
                  ) else {
                let output = (prepare.stderr.isEmpty ? prepare.stdout : prepare.stderr)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(400).description
                DispatchQueue.main.async {
                    completion(false, output.isEmpty ? "Snapshot Access migration could not be prepared" : output)
                }
                return
            }

            if state.prepared {
                guard self.waitForUnixSocketToClose(socketPath, timeoutSeconds: 5) else {
                    DispatchQueue.main.async {
                        completion(false, "The legacy Snapshot Access helper is still running")
                    }
                    return
                }
            }

            if state.prepared {
                DispatchQueue.main.sync {
                    self.unregisterStaleSnapshotAccessAgentRegistration()
                }
            }
            self.registerEmbeddedSnapshotAccessAgent { success, error in
                guard success else {
                    guard let migrationId = state.migrationId,
                          let migrationOwner = state.migrationOwner else {
                        completion(false, error ?? "Embedded Snapshot Access helper could not be started")
                        return
                    }
                    self.rollbackLaunchctlSnapshotAccessMigration(
                        cli: cli,
                        config: config,
                        data: data,
                        socketPath: socketPath,
                        migrationId: migrationId,
                        migrationOwner: migrationOwner,
                        message: error ?? "Embedded Snapshot Access helper could not be started",
                        completion: completion
                    )
                    return
                }
                // launchctl bootstrap can return before the helper has created its socket.
                // Wait for a verified helper before committing migration, otherwise commit
                // observes ENOENT and rolls the newly registered service back immediately.
                self.waitForEmbeddedSnapshotAccess(
                    cli: cli,
                    config: config,
                    data: data,
                    expectedPath: expectedPath,
                    expectedVersion: expectedVersion,
                    attempt: 0
                ) { ready, readinessError in
                    guard ready else {
                        let message = readinessError ?? "Embedded Snapshot Access helper did not become ready"
                        guard state.prepared,
                              let migrationId = state.migrationId,
                              let migrationOwner = state.migrationOwner else {
                            completion(false, message)
                            return
                        }
                        self.rollbackLaunchctlSnapshotAccessMigration(
                            cli: cli,
                            config: config,
                            data: data,
                            socketPath: socketPath,
                            migrationId: migrationId,
                            migrationOwner: migrationOwner,
                            message: message,
                            completion: completion
                        )
                        return
                    }
                    guard state.prepared else {
                        completion(true, nil)
                        return
                    }
                    guard let migrationId = state.migrationId,
                          let migrationOwner = state.migrationOwner else {
                        completion(false, "Snapshot Access migration returned no transaction id")
                        return
                    }
                    DispatchQueue.global(qos: .userInitiated).async {
                        let commit = self.runCommandCapture(
                            exe: cli,
                            args: [
                                "--json", "--config-dir", config, "--data-dir", data,
                                "snapshot-access", "commit-migration",
                                "--migration-id", migrationId,
                                "--migration-owner", migrationOwner,
                            ],
                            timeoutSeconds: 20
                        )
                        let output = (commit.stderr.isEmpty ? commit.stdout : commit.stderr)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .prefix(400).description
                        DispatchQueue.main.async {
                            guard commit.status != 0 else {
                                completion(true, nil)
                                return
                            }
                            self.rollbackLaunchctlSnapshotAccessMigration(
                                cli: cli,
                                config: config,
                                data: data,
                                socketPath: socketPath,
                                migrationId: migrationId,
                                migrationOwner: migrationOwner,
                                message: output.isEmpty ? "Snapshot Access migration could not be committed" : output,
                                completion: completion
                            )
                        }
                    }
                }
            }
        }
    }

    private func unregisterStaleSnapshotAccessAgentRegistration() {
        let agent = SMAppService.agent(plistName: "com.ivan.televybackup.snapshot-access.plist")
        do {
            try agent.unregister()
            appendLog("INFO: unregistered stale Snapshot Access SMAppService registration")
        } catch {
            appendLog("WARN: stale Snapshot Access SMAppService unregister failed: \(error.localizedDescription)")
        }
    }

    private func rollbackLaunchctlSnapshotAccessMigration(
        cli: String,
        config: String,
        data: String,
        socketPath: String,
        migrationId: String,
        migrationOwner: String,
        message: String,
        completion: @escaping (Bool, String?) -> Void
    ) {
        DispatchQueue.global(qos: .utility).async {
            let unregisterError = self.unregisterEmbeddedSnapshotAccessAgent()
            guard self.waitForUnixSocketToClose(socketPath, timeoutSeconds: 5) else {
                DispatchQueue.main.async {
                    let details = [
                        message,
                        unregisterError,
                        "The embedded Snapshot Access helper did not stop; rollback was not attempted",
                    ]
                    .compactMap { $0 }
                    .joined(separator: " ")
                    completion(false, details)
                }
                return
            }
            let rollbackMessage = [
                message,
                unregisterError.map { "The embedded Snapshot Access service could not be stopped: \($0)" },
            ]
            .compactMap { $0 }
            .joined(separator: " ")
            self.finishSnapshotAccessMigration(
                cli: cli,
                config: config,
                data: data,
                migrationId: migrationId,
                migrationOwner: migrationOwner,
                agent: nil,
                success: false,
                message: rollbackMessage,
                completion: completion
            )
        }
    }

    private func commitSnapshotAccessRegistration(
        cli: String,
        config: String,
        data: String,
        migrationId: String,
        migrationOwner: String,
        agent: SMAppService,
        attempt: Int,
        completion: @escaping (Bool, String?) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let commit = self.runCommandCapture(
                exe: cli,
                args: ["--json", "--config-dir", config, "--data-dir", data, "snapshot-access", "commit-migration", "--migration-id", migrationId, "--migration-owner", migrationOwner],
                timeoutSeconds: 20
            )
            if commit.status == 0 {
                DispatchQueue.main.async { completion(true, nil) }
                return
            }
            guard attempt < 10 else {
                let output = (commit.stderr.isEmpty ? commit.stdout : commit.stderr)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(400).description
                self.finishSnapshotAccessMigration(
                    cli: cli,
                    config: config,
                    data: data,
                    migrationId: migrationId,
                    migrationOwner: migrationOwner,
                    agent: agent,
                    success: false,
                    message: output.isEmpty ? "Snapshot Access did not start with the embedded identity" : output,
                    completion: completion
                )
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.commitSnapshotAccessRegistration(
                    cli: cli,
                    config: config,
                    data: data,
                    migrationId: migrationId,
                    migrationOwner: migrationOwner,
                    agent: agent,
                    attempt: attempt + 1,
                    completion: completion
                )
            }
        }
    }

    private func finishSnapshotAccessMigration(
        cli: String,
        config: String,
        data: String,
        migrationId: String?,
        migrationOwner: String?,
        agent: SMAppService?,
        success: Bool,
        message: String?,
        completion: @escaping (Bool, String?) -> Void
    ) {
        guard !success else {
            DispatchQueue.main.async { completion(true, nil) }
            return
        }
        guard let migrationId, !migrationId.isEmpty,
              let migrationOwner, !migrationOwner.isEmpty else {
            DispatchQueue.main.async {
                completion(false, [message, "migration rollback skipped because the transaction owner is unknown"]
                    .compactMap { $0 }
                    .joined(separator: " "))
            }
            return
        }
        // Renew the Rust-side owner immediately before touching SMAppService. An expired owner
        // must not be able to unregister a service that a later app instance has registered.
        DispatchQueue.global(qos: .utility).async {
            let renew = self.runCommandCapture(
                exe: cli,
                args: [
                    "--json", "--config-dir", config, "--data-dir", data,
                    "snapshot-access", "renew-migration",
                    "--migration-id", migrationId,
                    "--migration-owner", migrationOwner,
                ],
                timeoutSeconds: 20
            )
            guard renew.status == 0 else {
                let output = (renew.stderr.isEmpty ? renew.stdout : renew.stderr)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(300).description
                DispatchQueue.main.async {
                    let renewalMessage = output.isEmpty
                        ? "Snapshot Access migration ownership could not be renewed; rollback was not attempted"
                        : "Snapshot Access migration ownership could not be renewed; rollback was not attempted: \(output)"
                    completion(false, [message, renewalMessage].compactMap { $0 }.joined(separator: " "))
                }
                return
            }
            DispatchQueue.main.async {
                var preRollbackFailures = [String]()
                if let agent {
                    do {
                        try agent.unregister()
                    } catch {
                        self.appendLog("WARN: Snapshot Access SMAppService rollback failed: \(error.localizedDescription)")
                        preRollbackFailures.append("SMAppService rollback failed: \(error.localizedDescription)")
                    }
                }
                DispatchQueue.global(qos: .utility).async {
                let rollbackArgs = [
                    "--json", "--config-dir", config, "--data-dir", data,
                    "snapshot-access", "rollback-migration",
                    "--migration-id", migrationId,
                    "--migration-owner", migrationOwner,
                ]
                let rollback = self.runCommandCapture(
                    exe: cli,
                    args: rollbackArgs,
                    timeoutSeconds: 20
                )
                let rollbackState = try? JSONDecoder().decode(
                    SnapshotAccessMigrationRollbackResult.self,
                    from: Data(rollback.stdout.utf8)
                )
                DispatchQueue.main.async {
                    var failures = preRollbackFailures
                    if rollback.status != 0 {
                        let output = (rollback.stderr.isEmpty ? rollback.stdout : rollback.stderr)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .prefix(300).description
                        failures.append(output.isEmpty ? "legacy registration rollback failed" : output)
                    } else if rollbackState?.rolledBack != true {
                        failures.append("legacy registration rollback did not confirm completion")
                    }
                    var messages = failures
                    if let message { messages.insert(message, at: 0) }
                    let combinedMessage = messages.joined(separator: " ")
                    completion(false, combinedMessage.isEmpty ? "Snapshot Access migration failed" : combinedMessage)
                }
            }
        }
    }
    }

    func fetchSnapshotStatus(completion: @escaping (SnapshotControlStatus?, String?) -> Void) {
        let socketPath = controlSocketPath()
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<SnapshotControlStatus, ControlRequestFailure> = ControlIPCClient.request(
                socketPath: socketPath,
                method: "snapshot.status"
            )
            DispatchQueue.main.async {
                switch result {
                case let .success(status): completion(status, nil)
                case let .failure(error): completion(nil, controlFailureMessage(error))
                }
            }
        }
    }

    func installSnapshotMountHelper(completion: @escaping (Bool, String?, SnapshotControlStatus?) -> Void) {
        SnapshotMountHelperInstallation.perform(
            install: authorizeSnapshotMountHelperInstallation,
            registerAccess: { done in
                // Recheck even if this app instance previously cached registration readiness.
                self.snapshotAccessRegistrationReady = false
                self.ensureSnapshotAccessRegistration { success, error in
                    self.refreshRuntimeAfterSnapshotAccessRegistration()
                    done(success, error)
                }
            },
            refresh: fetchSnapshotStatus,
            isReady: {
                $0.serviceReachable && $0.mountHelperReadiness(
                    expectedBuildCommit: Bundle.main.object(forInfoDictionaryKey: "TelevyBackupSourceCommit") as? String
                ).isReady
            },
            readinessError: { $0.mountHelperError ?? $0.accessAppError },
            completion: completion
        )
    }

    private func authorizeSnapshotMountHelperInstallation(completion: @escaping (Bool, String?) -> Void) {
        guard let cli = cliPath() else {
            DispatchQueue.main.async { completion(false, "CLI is unavailable in this app bundle") }
            return
        }
        let config = configTomlPath().deletingLastPathComponent().path
        let data = guiControlDataDirURL().path
        let command = [cli, "--json", "--config-dir", config, "--data-dir", data, "snapshot-mount-helper", "install"]
            .map(shellQuote)
            .joined(separator: " ")
        let script = "do shell script \(appleScriptQuote(command)) with administrator privileges"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.runCommandCapture(exe: "/usr/bin/osascript", args: ["-e", script], timeoutSeconds: 180)
            let output = (result.stderr.isEmpty ? result.stdout : result.stderr)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(400).description
            let failure = output.isEmpty ? "Mount helper installation command failed (status \(result.status))" : output
            DispatchQueue.main.async { completion(result.status == 0, result.status == 0 ? nil : failure) }
        }
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func appleScriptQuote(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    func probeSnapshotVolume(path: String, completion: @escaping (SnapshotProbeResponse?, String?) -> Void) {
        let socketPath = controlSocketPath()
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<SnapshotProbeResponse, ControlRequestFailure> = ControlIPCClient.request(
                socketPath: socketPath,
                method: "snapshot.probe",
                params: ["sourcePath": path]
            )
            DispatchQueue.main.async {
                switch result {
                case let .success(probe): completion(probe, probe.snapshotSupported ? nil : (probe.reason ?? "Snapshot is not supported for this volume"))
                case let .failure(error): completion(nil, controlFailureMessage(error))
                }
            }
        }
    }

    func daemonPath() -> String? {
        let bundled = Bundle.main.bundleURL
            .appendingPathComponent("Contents")
            .appendingPathComponent("MacOS")
            .appendingPathComponent("televybackupd")
        if FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled.path
        }
        if let p = ProcessInfo.processInfo.environment["TELEVYBACKUP_DAEMON_PATH"], !p.isEmpty {
            return p
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        task.arguments = ["televybackupd"]
        let pipe = Pipe()
        task.standardOutput = pipe
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return out.isEmpty ? nil : out
        } catch {
            return nil
        }
    }

    func refresh(userInitiated: Bool = false) {
        if !didWriteStartupLog {
            didWriteStartupLog = true
            appendLog("UI started")
        }
        if userInitiated {
            DispatchQueue.main.async {
                if self.refreshInFlight { return }
                self.refreshInFlight = true
                self.showToast("Refreshing…", isError: false)
            }
        }
        recoverSnapshotBrowseSessions()
        DispatchQueue.global(qos: .utility).async {
            self.refreshSettings(withSecrets: false) {
                guard userInitiated else { return }
                DispatchQueue.main.async {
                    self.refreshInFlight = false
                    self.showToast("Refreshed", isError: false)
                }
            }
        }
    }

    func ensureStatusStreamRunning() {
        DispatchQueue.main.async {
            self.statusStreamReconnectWork?.cancel()
            self.statusStreamReconnectWork = nil
        }

        guard statusStreamTask == nil else { return }
        guard let cli = cliPath() else {
            appendLog("WARN: televybackup not found (falling back to status.json polling)")
            appendStatusActivity("Using status.json polling (CLI not found)")
            ensureStatusPollRunning()
            return
        }

        stopStatusPollIfNeeded()

        appendLog("Starting status stream")

        let task = Process()
        task.executableURL = URL(fileURLWithPath: cli)
        task.arguments = ["--json", "status", "stream"]
        task.environment = televybackupToolEnv()

        let out = Pipe()
        let err = Pipe()
        task.standardOutput = out
        task.standardError = err

        let bufLock = NSLock()
        var stdoutBuf = ""
        var stderrBuf = ""

        out.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { return }
            bufLock.lock()
            stdoutBuf += String(decoding: data, as: UTF8.self)
            var lines: [String] = []
            while let idx = stdoutBuf.firstIndex(of: "\n") {
                let line = String(stdoutBuf[..<idx])
                stdoutBuf.removeSubrange(...idx)
                lines.append(line)
            }
            bufLock.unlock()
            for line in lines {
                self.handleOutputLine(line)
            }
        }
        err.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { return }
            bufLock.lock()
            stderrBuf += String(decoding: data, as: UTF8.self)
            var lines: [String] = []
            while let idx = stderrBuf.firstIndex(of: "\n") {
                let line = String(stderrBuf[..<idx])
                stderrBuf.removeSubrange(...idx)
                lines.append(line)
            }
            bufLock.unlock()
            for line in lines {
                self.handleOutputLine(line)
            }
        }

        DispatchQueue.global(qos: .utility).async {
            do {
                try task.run()
                task.waitUntilExit()
            } catch {
                self.appendLog("ERROR: failed to start status stream: \(error)")
            }

            DispatchQueue.main.async {
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                self.statusStreamTask = nil
                // A managed daemon can become IPC-ready after the initial status-stream process
                // has already exited. Keep consuming its status.json while the stream reconnects
                // so the popover cannot remain on "Waiting for status..." indefinitely.
                self.ensureStatusPollRunning()
                self.onStatusStreamEnded?()
                self.scheduleStatusStreamReconnect()
            }
        }

        statusStreamTask = task
        statusStreamBackoffSeconds = 0.5
    }

    private func stopStatusPollIfNeeded() {
        if let t = statusPollTimer {
            t.cancel()
            statusPollTimer = nil
            appendStatusActivity("Stopped status.json polling (stream active)")
        }
    }

    private func ensureStatusPollRunning() {
        if statusPollTimer != nil { return }
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        t.schedule(deadline: .now() + 0.10, repeating: 1.0)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let url = self.statusJsonURL()
            guard let data = try? Data(contentsOf: url) else { return }
            guard let snap = try? JSONDecoder().decode(StatusSnapshot.self, from: data) else { return }
            DispatchQueue.main.async {
                if self.statusSnapshot?.generatedAt == snap.generatedAt { return }
                self.applyStatusSnapshot(snap)
            }
        }
        statusPollTimer = t
        t.activate()
    }

    /// Entry point for UI that must appear immediately (the status popover). Daemon startup and IPC
    /// readiness are blocking subprocess/socket work, so they run on the runtime-recovery queue;
    /// the popover renders the snapshot it already has and refreshes once the daemon settles.
    func recoverRuntimeFromPopover() {
        let now = Date()
        let shouldStart = withDaemonRuntimeLock { () -> Bool in
            if daemonRuntimeShutdownInProgress { return false }
            if popoverRuntimeRecoveryInFlight { return false }
            if let last = popoverRuntimeRecoveredAt, now.timeIntervalSince(last) < 1.5 { return false }
            popoverRuntimeRecoveryInFlight = true
            return true
        }
        guard shouldStart else { return }

        runtimeRecoveryQueue.async { [weak self] in
            guard let self else { return }
            self.ensureDaemonRunning()
            DispatchQueue.main.async {
                let shuttingDown = self.withDaemonRuntimeLock { () -> Bool in
                    self.popoverRuntimeRecoveryInFlight = false
                    if !self.daemonRuntimeShutdownInProgress {
                        self.popoverRuntimeRecoveredAt = Date()
                    }
                    return self.daemonRuntimeShutdownInProgress
                }
                guard !shuttingDown else { return }
                self.ensureStatusStreamRunning()
                self.refresh()
            }
        }
    }

    private func withDaemonRuntimeLock<T>(_ body: () -> T) -> T {
        daemonRuntimeLock.lock()
        defer { daemonRuntimeLock.unlock() }
        return body()
    }

    @discardableResult
    func ensureDaemonRunning() -> Bool {
        let blocked = withDaemonRuntimeLock {
            snapshotAccessRegistrationInFlight || daemonRuntimeShutdownInProgress
        }
        guard !blocked else { return false }
        let now = Date()
        let startThrottled = withDaemonRuntimeLock { () -> Bool in
            if let last = lastDaemonStartAttemptAt, now.timeIntervalSince(last) < 3 { return true }
            lastDaemonStartAttemptAt = now
            return false
        }
        if startThrottled {
            return waitForDaemonIpcReady(timeoutSeconds: 2.0)
        }

        let preferBundled = preferBundledDaemonForCurrentEnvironment()

        // If we are running in a dev/automation environment (custom dirs and/or keychain disabled),
        // a system launchd service won't inherit our env vars and will likely bind a different
        // data dir, so skip it and spawn our bundled daemon instead.
        if !preferBundled {
            // Teardown may have begun while this recovery was waiting for the lock or its caller.
            if withDaemonRuntimeLock({ daemonRuntimeShutdownInProgress }) { return false }
            // The CLI owns product-managed service recovery so disabled/unloaded services are
            // re-enabled and bootstrapped before kickstart. Only fall through when no compatible
            // product service is installed; an installed service failure must stay visible.
            if let managedServiceStart = startProductManagedDaemonViaCLI() {
                if managedServiceStart {
                    appendStatusActivity("Daemon started via product-managed service")
                } else {
                    appendStatusActivity("Product-managed daemon failed to start (see ui.log)")
                    scheduleDaemonIpcRetry()
                    return false
                }
                if waitForDaemonIpcReady(timeoutSeconds: 2.0) {
                    return true
                }
                appendStatusActivity("Daemon starting (IPC not ready yet)")
                scheduleDaemonIpcRetry()
                return false
            }

            // If there is no compatible product-managed service, preserve an already-ready IPC
            // instance (for example Homebrew) before trying other launchd/fallback paths.
            if waitForDaemonIpcReady(timeoutSeconds: 0.05) {
                return true
            }

            if isDaemonRunning() {
                if waitForDaemonIpcReady(timeoutSeconds: 1.5) {
                    return true
                }
            }

            if kickstartLaunchAgent(label: "homebrew.mxcl.televybackupd") {
                appendStatusActivity("Daemon kickstarted via launchd (homebrew.mxcl.televybackupd)")
                if waitForDaemonIpcReady(timeoutSeconds: 2.0) {
                    return true
                }
                appendStatusActivity("Daemon starting (IPC not ready yet)")
                scheduleDaemonIpcRetry()
                return false
            }
        }

        // Fallback: spawn a bundled or PATH daemon for local/dev runs.
        guard let daemon = daemonPath() else {
            appendLog("WARN: televybackupd not found (daemon auto-start unavailable)")
            showToast("Daemon not found (install televybackupd)", isError: true)
            return false
        }

        // Do not spawn a daemon after teardown has started.
        if withDaemonRuntimeLock({ daemonRuntimeShutdownInProgress }) { return false }

        let spawnReady = withDaemonRuntimeLock { () -> Bool in
            if daemonTask?.isRunning == true { return true }
            if daemonSpawnInFlight { return true }
            daemonSpawnInFlight = true
            return false
        }
        if spawnReady {
            return waitForDaemonIpcReady(timeoutSeconds: 2.0)
        }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: daemon)
        task.environment = televybackupToolEnv()
        task.currentDirectoryURL = URL(fileURLWithPath: daemon).deletingLastPathComponent()

        // Best-effort logging for the spawned daemon (dev fallback).
        let logDir = logDirURL()
        try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        let outPath = logDir.appendingPathComponent("televybackupd.spawned.log").path
        if FileManager.default.fileExists(atPath: outPath) == false {
            _ = FileManager.default.createFile(atPath: outPath, contents: Data())
        }
        if let fh = try? FileHandle(forWritingTo: URL(fileURLWithPath: outPath)) {
            _ = try? fh.seekToEnd()
            let pipe = Pipe()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { return }
                try? fh.write(contentsOf: data)
            }
            task.standardOutput = pipe
            task.standardError = pipe
        }

        do {
            try task.run()
            withDaemonRuntimeLock {
                daemonTask = task
                daemonSpawnInFlight = false
            }
            appendStatusActivity("Daemon spawned (\(daemon))")
            return waitForDaemonIpcReady(timeoutSeconds: 2.0)
        } catch {
            withDaemonRuntimeLock { daemonSpawnInFlight = false }
            appendLog("ERROR: failed to start daemon: \(error)")
            showToast("Failed to start daemon (see ui.log)", isError: true)
            return false
        }
    }

    private func scheduleDaemonIpcRetry() {
        DispatchQueue.main.async {
            self.daemonIpcRetryWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.invalidateSnapshotBrowseRecovery()
                if self.ensureDaemonRunning() {
                    self.recoverSnapshotBrowseSessionsIfNeeded()
                }
            }
            self.daemonIpcRetryWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
                guard !work.isCancelled else { return }
                self.runtimeRecoveryQueue.async(execute: work)
            }
        }
    }

    private func runAfterDaemonReady(attempt: Int = 0, action: @escaping () -> Void) {
        guard ensureDaemonRunning() else {
            guard attempt < 20 else {
                showToast("Daemon unavailable", isError: true)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.runAfterDaemonReady(attempt: attempt + 1, action: action)
            }
            return
        }
        action()
    }

    private func preferBundledDaemonForCurrentEnvironment() -> Bool {
        if isDevAppVariant() { return true }
        if effectiveDisableKeychain() { return true }
        if launchOverrides.dataDir != nil { return true }
        if launchOverrides.configDir != nil { return true }

        let env = ProcessInfo.processInfo.environment
        if let v = env["TELEVYBACKUP_DATA_DIR"], !v.isEmpty { return true }
        if let v = env["TELEVYBACKUP_CONFIG_DIR"], !v.isEmpty { return true }
        return false
    }

    private func homebrewDaemonEnvironment() -> [String: String]? {
        let brewCandidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        for brew in brewCandidates where FileManager.default.isExecutableFile(atPath: brew) {
            let prefix = runCommandCapture(
                exe: brew,
                args: ["--prefix"],
                timeoutSeconds: 3
            )
            guard prefix.status == 0 else { continue }
            let path = prefix.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { continue }
            let root = URL(fileURLWithPath: path, isDirectory: true)
            return [
                "TELEVYBACKUP_CONFIG_DIR": root.appendingPathComponent("etc/televybackup").path,
                "TELEVYBACKUP_DATA_DIR": root.appendingPathComponent("var/lib/televybackup").path,
            ]
        }
        return nil
    }

    private func waitForDaemonIpcReady(timeoutSeconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        let dataDir = effectiveDataDirURL()

        let controlSock = dataDir.appendingPathComponent("ipc").appendingPathComponent("control.sock").path
        let vaultSock = dataDir.appendingPathComponent("ipc").appendingPathComponent("vault.sock").path

        while Date() < deadline {
            if isUnixSocketConnectable(controlSock) && isUnixSocketConnectable(vaultSock) {
                return true
            }
            let tick = min(0.05, max(0, deadline.timeIntervalSinceNow))
            if tick <= 0 { break }
            if Thread.isMainThread {
                // Avoid freezing the UI while waiting for daemon IPC readiness.
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(tick))
            } else {
                Thread.sleep(forTimeInterval: tick)
            }
        }
        return false
    }

    private func isUnixSocketConnectable(_ path: String) -> Bool {
        // Existence is not enough: stale socket files may remain after a crash.
        guard FileManager.default.fileExists(atPath: path) else { return false }

        // Keep it simple and portable: attempt a connect() to an AF_UNIX socket.
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)

        // sun_path is a fixed-size tuple; ensure we don't overflow it.
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard path.utf8.count <= maxLen else { return false }

        _ = path.withCString { cs in
            strncpy(&addr.sun_path.0, cs, maxLen)
        }

        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, len)
            }
        }
        return rc == 0
    }

    private func isDaemonRunning() -> Bool {
        let res = runCommandCapture(exe: "/usr/bin/pgrep", args: ["-x", "televybackupd"], timeoutSeconds: 2)
        return res.status == 0
    }

    private func kickstartLaunchAgent(label: String) -> Bool {
        let uid = getuid()
        let service = "gui/\(uid)/\(label)"
        let kick = runCommandCapture(exe: "/bin/launchctl", args: ["kickstart", "-k", service], timeoutSeconds: 3)
        if kick.status == 0 {
            return true
        }
        let start = runCommandCapture(exe: "/bin/launchctl", args: ["start", service], timeoutSeconds: 3)
        return start.status == 0
    }

    /// Returns nil when the product-managed service is absent or bound to another environment.
    /// A non-nil false result means a compatible service was found but its explicit start failed.
    private func startProductManagedDaemonViaCLI() -> Bool? {
        guard let cli = cliPath() else {
            appendLog("ERROR: bundled CLI unavailable; cannot recover product-managed daemon")
            return nil
        }
        let config = configTomlPath().deletingLastPathComponent().path
        let data = guiControlDataDirURL().path
        let statusResult = runCommandCapture(
            exe: cli,
            args: ["--json", "--config-dir", config, "--data-dir", data, "daemon", "service-status"],
            timeoutSeconds: 5
        )
        guard statusResult.status == 0 else {
            let output = (statusResult.stderr.isEmpty ? statusResult.stdout : statusResult.stderr)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            appendLog("ERROR: product-managed daemon service status failed: \(output.isEmpty ? "exit=\(statusResult.status)" : output)")
            showToast("Managed daemon status unavailable (see ui.log)", isError: true)
            return false
        }
        guard let statusData = statusResult.stdout.data(using: .utf8),
              let status = try? JSONDecoder().decode(ManagedServiceStatus.self, from: statusData)
        else {
            appendLog("ERROR: product-managed daemon service status returned invalid JSON")
            showToast("Managed daemon status invalid (see ui.log)", isError: true)
            return false
        }
        guard status.installed, status.environmentMatch == true else {
            return nil
        }

        let startResult = runCommandCapture(
            exe: cli,
            args: ["--json", "--config-dir", config, "--data-dir", data, "daemon", "start"],
            timeoutSeconds: 8
        )
        guard startResult.status == 0 else {
            let output = (startResult.stderr.isEmpty ? startResult.stdout : startResult.stderr)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            appendLog("ERROR: product-managed daemon start failed: \(output)")
            showToast("Managed daemon failed to start (see ui.log)", isError: true)
            return false
        }
        return true
    }

    private func scheduleStatusStreamReconnect() {
        if statusStreamReconnectWork != nil { return }
        let delay = min(statusStreamBackoffSeconds, 30.0)
        statusStreamBackoffSeconds = min(statusStreamBackoffSeconds * 1.8, 30.0)

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.statusStreamReconnectWork = nil
            self.ensureStatusStreamRunning()
        }
        statusStreamReconnectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func requestPopoverResize() {
        // Intentionally an invalidation signal (not a height): AppDelegate will recompute the
        // real SwiftUI fitting height (sizeThatFits) and apply the clamp/jitter threshold.
        popoverResizeToken &+= 1
    }

    func targetsListMaxHeight() -> CGFloat {
        max(160, PopoverSizing.maxHeight - PopoverSizing.chromeHeightEstimate)
    }

    func targetsEmptyStateHeight() -> CGFloat {
        PopoverSizing.emptyStateHeight
    }

    func estimatedTargetsRowsHeight(targetCount: Int) -> CGFloat {
        CGFloat(max(0, targetCount)) * PopoverSizing.rowHeight
    }

    private func targetsCompactListInsets() -> EdgeInsets {
        EdgeInsets(
            top: PopoverSizing.listInsetCompactTop,
            leading: 0,
            bottom: PopoverSizing.listInsetCompactBottom,
            trailing: 0
        )
    }

    func shouldScrollTargetsList(contentRowsHeight: CGFloat) -> Bool {
        let compact = targetsCompactListInsets()
        let compactTotal = contentRowsHeight + compact.top + compact.bottom
        return compactTotal > targetsListMaxHeight() + 0.5
    }

    func desiredTargetsListHeight(contentRowsHeight: CGFloat) -> CGFloat {
        let insets = shouldScrollTargetsList(contentRowsHeight: contentRowsHeight)
            ? targetsListInsets()
            : targetsListInsets(scrollEnabled: false)
        let total = contentRowsHeight + insets.top + insets.bottom
        return min(targetsListMaxHeight(), max(1, ceil(total)))
    }

    func estimatedTargetsListContentHeight(targetCount: Int) -> CGFloat {
        estimatedTargetsRowsHeight(targetCount: targetCount)
            + PopoverSizing.listInsetTop + PopoverSizing.listInsetBottom
    }

    func targetsListInsets(scrollEnabled: Bool = true) -> EdgeInsets {
        if scrollEnabled {
            return EdgeInsets(top: PopoverSizing.listInsetTop, leading: 0, bottom: PopoverSizing.listInsetBottom, trailing: 0)
        }
        return targetsCompactListInsets()
    }

    func copyStatusSnapshotJsonToClipboard() {
        guard let statusSnapshot else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(statusSnapshot),
              let text = String(data: data, encoding: .utf8)
        else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast("Copied status JSON", isError: false)
    }

    func revealStatusSourceInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([statusJsonURL()])
    }

    func revealTargetFolderInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([
            URL(fileURLWithPath: path, isDirectory: true),
        ])
    }

    func isBrowseMounted(targetId: String) -> Bool {
        browseMountLock.lock()
        defer { browseMountLock.unlock() }
        return browseMountsByTargetId[targetId] != nil
    }

    func isBrowseInFlight(targetId: String) -> Bool {
        browseMountLock.lock()
        defer { browseMountLock.unlock() }
        return browseTargetsInFlight.contains(targetId)
    }

    func isBrowseEjecting(targetId: String) -> Bool {
        browseMountLock.lock()
        defer { browseMountLock.unlock() }
        return browseEjectTargetsInFlight.contains(targetId)
    }

    func snapshotBrowseMenuEntries() -> [SnapshotBrowseMenuEntry] {
        browseMountLock.lock()
        let mountedTargetIDs = Set(browseMountsByTargetId.keys)
        let browsingTargetIDs = browseTargetsInFlight
        let ejectingTargetIDs = browseEjectTargetsInFlight
        browseMountLock.unlock()

        var targets = statusStore.snapshot?.targets.map {
            SnapshotBrowseMenuTargetInput(id: $0.targetId, label: $0.label)
        } ?? []
        let knownTargetIDs = Set(targets.map(\.id))
        let extraIDs = (mountedTargetIDs.union(browsingTargetIDs).union(ejectingTargetIDs))
            .subtracting(knownTargetIDs)
            .sorted()
        targets.append(contentsOf: extraIDs.map { SnapshotBrowseMenuTargetInput(id: $0, label: nil) })

        return SnapshotBrowsePresentation.menuEntries(
            targets: targets,
            mountedTargetIDs: mountedTargetIDs,
            browsingTargetIDs: browsingTargetIDs,
            ejectingTargetIDs: ejectingTargetIDs
        )
    }

    private func setBrowseTargetInFlight(_ targetId: String, active: Bool) {
        browseMountLock.lock()
        if active {
            browseTargetsInFlight.insert(targetId)
        } else {
            browseTargetsInFlight.remove(targetId)
        }
        browseMountLock.unlock()
    }

    private func setBrowseEjectInFlight(_ targetId: String, active: Bool) {
        browseMountLock.lock()
        if active {
            browseEjectTargetsInFlight.insert(targetId)
        } else {
            browseEjectTargetsInFlight.remove(targetId)
        }
        browseMountLock.unlock()
    }

    private func startStatusStaleTimer() {
        if statusStaleTimer != nil { return }
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        t.schedule(deadline: .now() + 0.3, repeating: 0.5)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.statusStore.latestSnapshot != nil else { return }
            self.statusStore.refreshConnectionPhase()
            let level = self.statusStore.connectionPhase.rawValue
            if level != self.statusStaleLevel {
                self.statusStaleLevel = level
                if level == 1 {
                    self.appendStatusActivity("Stale (> \(StatusFreshness.staleMs / 1000)s since generatedAt)")
                } else if level == 2 {
                    self.appendStatusActivity("Disconnected (> \(StatusFreshness.disconnectedMs / 1000)s since generatedAt)")
                } else {
                    self.appendStatusActivity("Fresh (updates resumed)")
                }
            }
        }
        statusStaleTimer = t
        t.activate()
    }

    private func appendStatusActivity(_ text: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.appendStatusActivity(text) }
            return
        }
        let item = StatusActivityItem(at: Date(), text: text)
        statusActivity.append(item)
        if statusActivity.count > 200 {
            statusActivity.removeFirst(statusActivity.count - 200)
        }
    }

    private func updateRateSample(targetId: String, uploaded: Int64?, downloaded: Int64?) {
        let now = Date()
        let cur = RateSample(at: now, uploaded: uploaded, downloaded: downloaded)

        defer {
            lastRateSampleByTargetId[targetId] = cur
        }

        guard let prev = lastRateSampleByTargetId[targetId] else { return }
        let dt = now.timeIntervalSince(prev.at)
        if dt < 0.3 || dt > 10.0 { return }

        func deltaBytes(_ cur: Int64?, _ prev: Int64?) -> Int64? {
            guard let cur, let prev else { return nil }
            let d = cur - prev
            if d <= 0 { return nil }
            return d
        }

        let upDelta = deltaBytes(uploaded, prev.uploaded)
        let downDelta = deltaBytes(downloaded, prev.downloaded)
        if upDelta == nil && downDelta == nil { return }

        let upBps = upDelta.map { Int64(Double($0) / dt) }.flatMap { $0 > 0 ? $0 : nil }
        let downBps = downDelta.map { Int64(Double($0) / dt) }.flatMap { $0 > 0 ? $0 : nil }

        var next = targetRateEstimates
        next[targetId] = TargetRateEstimate(uploadBytesPerSecond: upBps, downloadBytesPerSecond: downBps, updatedAt: now)
        targetRateEstimates = next
    }

    private func applyStatusSnapshot(_ snap: StatusSnapshot) {
        statusStore.ingest(snap)
    }

    private func handlePublishedStatusSnapshot(_ snap: StatusSnapshot) {
        reconcileBackupRequest(with: snap)
        reconcileBackupStopRequest(with: snap)
        appendStatusActivity("Snapshot received (schema=\(snap.schemaVersion), targets=\(snap.targets.count))")

        // UI-only rate estimates based on monotonic progress counters. These are used to derive
        // per-target download speeds (core doesn't expose them directly).
        for t in snap.targets {
            let p = t.progress
            if p?.bytesUploaded != nil || p?.bytesDownloaded != nil {
                updateRateSample(targetId: t.targetId, uploaded: p?.bytesUploaded, downloaded: p?.bytesDownloaded)
            }
        }

        // Keep run history in sync with daemon-triggered runs:
        // - Refresh when a target transitions into running so the new NDJSON file (run.start) appears immediately.
        var observedRunStart: Bool = false
        for t in snap.targets {
            let prev = lastObservedTargetStateByTargetId[t.targetId]
            if prev != t.state {
                if let prev {
                    appendStatusActivity("Target \(t.targetId) state \(prev) -> \(t.state)")
                } else {
                    appendStatusActivity("Target \(t.targetId) state \(t.state)")
                }
                lastObservedTargetStateByTargetId[t.targetId] = t.state
                if t.state == "running" {
                    observedRunStart = true
                }
            }
        }
        if observedRunStart {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.refreshRunHistory()
            }
        }

        // Surface "what happened" for very short runs: show a toast when we observe a new lastRun.
        var observedNewLastRun: Bool = false
        for t in snap.targets {
            guard let finishedAt = t.lastRun?.finishedAt, !finishedAt.isEmpty else { continue }
            let prevFinishedAt = lastNotifiedRunFinishedAtByTargetId[t.targetId]
            if prevFinishedAt == nil {
                // First time we see this target's lastRun; don't toast on startup, but refresh
                // History so the UI can pick up the corresponding NDJSON log file.
                lastNotifiedRunFinishedAtByTargetId[t.targetId] = finishedAt
                observedNewLastRun = true
                appendStatusActivity(lastRunActivityText(target: t))
                continue
            }
            guard prevFinishedAt != finishedAt else { continue }
            lastNotifiedRunFinishedAtByTargetId[t.targetId] = finishedAt
            observedNewLastRun = true
            appendStatusActivity(lastRunActivityText(target: t))

            guard let d = parseIsoDate(finishedAt) else { continue }
            let ageSeconds = Int(Date().timeIntervalSince(d))
            if ageSeconds < 0 || ageSeconds > StatusFreshness.toastMaxAgeSeconds { continue }

            let label = (t.label?.isEmpty == false) ? (t.label ?? t.targetId) : t.targetId
            let runStatus = t.lastRun?.status ?? "unknown"
            if runStatus == "failed" {
                let code = t.lastRun?.errorCode ?? "failed"
                showToast("\(label) • Failed (\(code))", isError: true)
                continue
            }
            if runStatus == "succeeded" {
                var parts: [String] = []
                if let files = t.lastRun?.filesIndexed, files > 0 {
                    parts.append("\(files) files")
                }
                if let uploaded = t.lastRun?.bytesUploaded, uploaded > 0 {
                    parts.append("+\(formatBytes(uploaded))")
                } else if let saved = t.lastRun?.bytesDeduped, saved > 0 {
                    parts.append("saved \(formatBytes(saved))")
                }
                if let dur = t.lastRun?.durationSeconds, dur > 0 {
                    parts.append(formatDuration(dur))
                }
                let suffix = parts.isEmpty ? "" : (" • " + parts.joined(separator: " • "))
                showToast("\(label) • Backup finished\(suffix)", isError: false)
            }
        }

        // Daemon-triggered backups don't have a CLI process exit hook, so refresh the run history
        // when we observe a new `lastRun`.
        if observedNewLastRun {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.refreshRunHistory()
            }
        }

    }

    private func lastRunActivityText(target t: StatusTarget) -> String {
        let status = t.lastRun?.status ?? "unknown"
        if status == "failed" {
            let code = (t.lastRun?.errorCode?.isEmpty == false) ? (t.lastRun?.errorCode ?? "failed") : "failed"
            return "Target \(t.targetId) lastRun failed (\(code))"
        }

        var parts: [String] = []
        parts.append("Target \(t.targetId) lastRun \(status)")
        if let files = t.lastRun?.filesIndexed, files > 0 {
            parts.append("\(files) files")
        }
        if let uploaded = t.lastRun?.bytesUploaded, uploaded > 0 {
            parts.append("+\(formatBytes(uploaded))")
        } else if let saved = t.lastRun?.bytesDeduped, saved > 0 {
            parts.append("saved \(formatBytes(saved))")
        }
        if let dur = t.lastRun?.durationSeconds, dur > 0 {
            parts.append(formatDuration(dur))
        }
        return parts.joined(separator: " • ")
    }

    private func parseIsoDate(_ s: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: s) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: s)
    }

    func refreshSecretsPresence(force: Bool = false) {
        DispatchQueue.main.async {
            if self.secretPresenceFetchInFlight { return }
            if self.secretPresenceKnown && !force { return }
            self.secretPresenceFetchInFlight = true
            DispatchQueue.global(qos: .utility).async {
                self.refreshSettings(withSecrets: true)
                DispatchQueue.main.async {
                    self.secretPresenceFetchInFlight = false
                }
            }
        }
    }

    private func updateTelegramStatus() {
        let apiId = Int(mtprotoApiId.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let configured = botTokenPresent
            && masterKeyPresent
            && !chatId.isEmpty
            && apiId > 0
            && mtprotoApiHashPresent
        telegramOk = configured
        if telegramValidateOk == true {
            telegramStatusText = "Telegram Storage • Connected"
        } else if configured {
            telegramStatusText = "Telegram Storage • Not validated"
        } else {
            telegramStatusText = "Telegram Storage • Offline"
        }
    }

    static func maskedTokenPlaceholder() -> String {
        String(repeating: "•", count: 18)
    }

    func saveSettings() {
        do {
            try writeConfigToml()
            appendLog("Saved: \(configTomlPath().path)")
            DispatchQueue.global(qos: .utility).async {
                self.refreshSettings(withSecrets: false)
            }
        } catch {
            appendLog("ERROR: save config failed: \(error)")
            if error is LegacyConfigWriteError {
                showToast("Save disabled for settings v2 (open Settings)", isError: true)
            } else {
                showToast("Save failed (see ui.log)", isError: true)
            }
        }
    }

    func setBotToken() {
        guard let cli = cliPath() else {
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            return
        }
        if botTokenDraftIsMasked {
            showToast("Paste a new token to replace", isError: true)
            return
        }
        let token = botTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            appendLog("ERROR: bot token is empty")
            showToast("Bot token is empty", isError: true)
            return
        }
        showToast("Saving token…", isError: false)
        runProcess(
            exe: cli,
            args: ["--json", "secrets", "set-telegram-bot-token"],
            stdin: token + "\n",
            updateTaskState: false,
            onExit: { status in
                if status == 0 {
                    self.botTokenDraft = Self.maskedTokenPlaceholder()
                    self.botTokenDraftIsMasked = true
                    self.showToast("Saved (encrypted)", isError: false)
                    self.botTokenPresent = true
                    self.secretPresenceKnown = true
                    self.updateTelegramStatus()
                } else {
                    self.showToast("Failed to save token (see ui.log)", isError: true)
                }
            }
        )
    }

    func initMasterKey() {
        guard let cli = cliPath() else {
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            return
        }
        showToast("Ensuring master key…", isError: false)

        runProcess(
            exe: cli,
            args: ["--json", "secrets", "migrate-keychain"],
            updateTaskState: false,
            onExit: { status in
                self.refreshSecretsPresence(force: true)
                if status != 0 {
                    self.showToast("Migration failed (see ui.log)", isError: true)
                    self.updateTelegramStatus()
                    return
                }

                if self.masterKeyPresent {
                    self.showToast("Master key ready", isError: false)
                    self.updateTelegramStatus()
                    return
                }

                self.runProcess(
                    exe: cli,
                    args: ["--json", "secrets", "init-master-key"],
                    updateTaskState: false,
                    onExit: { status2 in
                        self.refreshSecretsPresence(force: true)
                        if status2 == 0 {
                            self.showToast("Master key created (encrypted)", isError: false)
                        } else {
                            self.showToast("Failed to init master key (see ui.log)", isError: true)
                        }
                        self.updateTelegramStatus()
                    }
                )
            }
        )
    }

    func migrateKeychainSecrets() {
        guard let cli = cliPath() else {
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            return
        }
        showToast("Migrating Keychain secrets…", isError: false)
        runProcess(
            exe: cli,
            args: ["--json", "secrets", "migrate-keychain"],
            updateTaskState: false,
            onExit: { status in
                self.refreshSecretsPresence(force: true)
                if status == 0 {
                    self.showToast("Migration complete", isError: false)
                } else {
                    self.showToast("Migration failed (see ui.log)", isError: true)
                }
                self.updateTelegramStatus()
            }
        )
    }

    func setMtprotoApiHash() {
        guard let cli = cliPath() else {
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            return
        }
        if mtprotoApiHashDraftIsMasked {
            showToast("Paste a new api_hash to replace", isError: true)
            return
        }
        let apiHash = mtprotoApiHashDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiHash.isEmpty else {
            appendLog("ERROR: mtproto api_hash is empty")
            showToast("API hash is empty", isError: true)
            return
        }
        showToast("Saving api_hash…", isError: false)
        runProcess(
            exe: cli,
            args: ["--json", "secrets", "set-telegram-api-hash"],
            stdin: apiHash + "\n",
            updateTaskState: false,
            onExit: { status in
                self.refreshSecretsPresence(force: true)
                if status == 0 {
                    self.mtprotoApiHashDraft = Self.maskedTokenPlaceholder()
                    self.mtprotoApiHashDraftIsMasked = true
                    self.showToast("Saved (encrypted)", isError: false)
                    self.mtprotoApiHashPresent = true
                } else {
                    self.showToast("Failed to save api_hash (see ui.log)", isError: true)
                }
                self.updateTelegramStatus()
            }
        )
    }

    func clearMtprotoSession() {
        guard let cli = cliPath() else {
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            return
        }
        showToast("Clearing MTProto session…", isError: false)
        runProcess(
            exe: cli,
            args: ["--json", "secrets", "clear-telegram-mtproto-session"],
            updateTaskState: false,
            onExit: { status in
                self.refreshSecretsPresence(force: true)
                if status == 0 {
                    self.showToast("Session cleared", isError: false)
                } else {
                    self.showToast("Failed to clear session (see ui.log)", isError: true)
                }
                self.updateTelegramStatus()
            }
        )
    }

    func testConnection() {
        guard let cli = cliPath() else {
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            return
        }
        showToast("Testing connection…", isError: false)
        DispatchQueue.main.async {
            self.telegramValidateOk = nil
            self.telegramValidateText = "Testing…"
        }
        runProcess(
            exe: cli,
            args: ["--json", "telegram", "validate"],
            timeoutSeconds: 90,
            onTimeout: {
                self.telegramValidateOk = false
                self.telegramValidateText = "Timed out"
                self.showToast("Test timed out (check network)", isError: true)
            },
            updateTaskState: false,
            onExit: { status in
                if status == 0 {
                    self.telegramValidateOk = true
                    self.telegramValidateText = "Connected"
                    self.showToast("Telegram OK", isError: false)
                } else {
                    self.telegramValidateOk = false
                    self.telegramValidateText = "Failed (see ui.log)"
                    self.showToast("Test failed (see ui.log)", isError: true)
                }
                self.refreshSecretsPresence(force: true)
                self.updateTelegramStatus()
            }
        )
    }

    func backupRun(targetId: String) {
        enqueueBackup(targetIds: [targetId], allEnabled: false)
    }

    func promptRestoreLatest(targetId: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Restore"
        panel.message = "Choose an empty folder to restore into"

        let response = panel.runModal()
        guard response == .OK, let url = panel.url else { return }

        let path = url.path
        do {
            let items = try FileManager.default.contentsOfDirectory(atPath: path)
            if !items.isEmpty {
                showToast("Folder must be empty", isError: true)
                return
            }
        } catch {
            appendLog("ERROR: failed to read restore destination: \(error)")
            showToast("Failed to read folder (see ui.log)", isError: true)
            return
        }

        restoreLatest(targetId: targetId, destinationPath: path)
    }

    func restoreLatest(targetId: String, destinationPath: String) {
        guard let cli = cliPath() else {
            recordLocalTaskFailure(kind: "restore", errorCode: "cli.not_found")
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            return
        }
        runAfterDaemonReady {
            self.showToast("Starting restore…", isError: false)
            self.runProcess(
                exe: cli,
                args: [
                    "--events",
                    "restore",
                    "latest",
                    "--target-id",
                    targetId,
                    "--target",
                    destinationPath,
                ],
                timeoutSeconds: nil,
                onExit: { _ in
                    self.refreshRunHistory()
                }
            )
        }
    }

    func verifyLatest(targetId: String) {
        guard let cli = cliPath() else {
            recordLocalTaskFailure(kind: "verify", errorCode: "cli.not_found")
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            return
        }
        runAfterDaemonReady {
            self.showToast("Starting verify…", isError: false)
            self.runProcess(
                exe: cli,
                args: [
                    "--events",
                    "verify",
                    "latest",
                    "--target-id",
                    targetId,
                ],
                timeoutSeconds: nil,
                onExit: { _ in
                    self.refreshRunHistory()
                }
            )
        }
    }

    func chooseSourceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose"
        panel.message = "Choose a folder to back up"
        if !sourcePath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: sourcePath)
        }
        let response = panel.runModal()
        if response == .OK, let url = panel.url {
            self.sourcePath = url.path
            showToast("Source selected", isError: false)
            saveSettings()
        }
    }

    func openLogs() {
        let dir = logDirURL()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            showToast("Failed to create logs folder", isError: true)
            return
        }
        if !NSWorkspace.shared.open(dir) {
            showToast("Failed to open logs folder", isError: true)
        }
    }

    func refreshRunHistory(limit: Int = 200) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.refreshRunHistory(limit: limit) }
            return
        }
        if runHistoryRefreshInFlight { return }
        runHistoryRefreshInFlight = true

        let dir = logDirURL()
        DispatchQueue.global(qos: .utility).async {
            defer {
                DispatchQueue.main.async {
                    self.runHistoryRefreshInFlight = false
                }
            }

            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let files = try FileManager.default.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                )
                let ndjson = files
                    .filter { $0.lastPathComponent.hasPrefix("sync-") && $0.pathExtension == "ndjson" }
                    .sorted { a, b in
                        let ad = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                            ?? .distantPast
                        let bd = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                            ?? .distantPast
                        if ad != bd { return ad > bd }
                        return a.lastPathComponent > b.lastPathComponent
                    }

                var out: [RunLogSummary] = []
                out.reserveCapacity(min(limit, ndjson.count))
                for url in ndjson {
                    if out.count >= limit { break }
                    if let item = self.parseRunLogSummary(url: url) {
                        out.append(item)
                    }
                }

                DispatchQueue.main.async {
                    self.runHistory = out
                }
            } catch {
                DispatchQueue.main.async {
                    self.appendLog("ERROR: refresh run history failed: \(error)")
                    self.showToast("Failed to read run logs", isError: true)
                    self.runHistory = []
                }
            }
        }
    }

    func parseRunLogSummary(url: URL) -> RunLogSummary? {
        var runId: String?
        var kind: String?
        var targetId: String?
        var endpointId: String?
        var sourcePath: String?
        var status: String?
        var errorCode: String?
        var errorReason: String?
        var durationSeconds: Double?
        var snapshotId: String?

        var bytesUploaded: Int64?
        var bytesDeduped: Int64?
        var bytesWritten: Int64?
        var bytesChecked: Int64?
        var filesRestored: Int64?
        var chunksDownloaded: Int64?
        var chunksChecked: Int64?
        var ignoreRuleFiles: Int64?
        var ignoreInvalidRules: Int64?

        var startedAt: Date?
        var finishedAt: Date?
        var sawStart: Bool = false
        var sawFinish: Bool = false
        var lastObservedAt: Date?
        var legacyFailure: (code: String, reason: String?, at: Date?)?

        func applyLine(_ line: String) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return }

            let ts = obj["timestamp"] as? String
            let fields = obj["fields"] as? [String: Any]
            let event = fields?["event"] as? String
            if let ts, let date = Self.parseIso8601(ts) {
                lastObservedAt = max(lastObservedAt ?? date, date)
            }
            if event == "run.start" {
                sawStart = true
                runId = (fields?["run_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? runId
                kind = fields?["kind"] as? String ?? kind
                targetId = (fields?["target_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? targetId
                endpointId = (fields?["endpoint_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? endpointId
                sourcePath = (fields?["source_path"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? sourcePath
                snapshotId = (fields?["snapshot_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? snapshotId
                if startedAt == nil, let ts, let d = Self.parseIso8601(ts) {
                    startedAt = d
                }
                return
            }

            if event == "run.finish" {
                if let current = runId, let incoming = fields?["run_id"] as? String, incoming != current { return }
                if let current = targetId, let incoming = fields?["target_id"] as? String, incoming != current { return }
                sawFinish = true
                runId = (fields?["run_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? runId
                kind = fields?["kind"] as? String ?? kind
                targetId = (fields?["target_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? targetId
                endpointId = (fields?["endpoint_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? endpointId
                sourcePath = (fields?["source_path"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? sourcePath
                status = fields?["status"] as? String ?? status
                errorCode = fields?["error_code"] as? String ?? errorCode
                errorReason = fields?["error_reason"] as? String
                durationSeconds = (fields?["duration_seconds"] as? NSNumber)?.doubleValue ?? durationSeconds
                snapshotId = (fields?["snapshot_id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? snapshotId

                bytesUploaded = (fields?["bytes_uploaded"] as? NSNumber)?.int64Value ?? bytesUploaded
                bytesDeduped = (fields?["bytes_deduped"] as? NSNumber)?.int64Value ?? bytesDeduped
                bytesWritten = (fields?["bytes_written"] as? NSNumber)?.int64Value ?? bytesWritten
                bytesChecked = (fields?["bytes_checked"] as? NSNumber)?.int64Value ?? bytesChecked
                filesRestored = (fields?["files_restored"] as? NSNumber)?.int64Value ?? filesRestored
                chunksDownloaded = (fields?["chunks_downloaded"] as? NSNumber)?.int64Value ?? chunksDownloaded
                chunksChecked = (fields?["chunks_checked"] as? NSNumber)?.int64Value ?? chunksChecked
                ignoreRuleFiles = (fields?["ignore_rule_files"] as? NSNumber)?.int64Value ?? ignoreRuleFiles
                ignoreInvalidRules = (fields?["ignore_invalid_rules"] as? NSNumber)?.int64Value ?? ignoreInvalidRules

                if let ts, let d = Self.parseIso8601(ts) {
                    finishedAt = d
                }
                return
            }

            // Earlier daemons ended snapshot setup without run.finish. Infer only these
            // terminal branches, scoped to this run's target (and run ID when present).
            if sawStart, kind == "backup",
               let event,
               ["snapshot.acquire_failed", "snapshot.probe_failed", "snapshot.waiting_for_source_volume"].contains(event),
               let targetId, fields?["target_id"] as? String == targetId,
               (fields?["run_id"] as? String).map({ $0 == runId }) ?? true {
                legacyFailure = (
                    event == "snapshot.waiting_for_source_volume" ? "snapshot.source_unavailable" : event,
                    BackupFailurePresentation.legacyReason(message: fields?["error"] as? String),
                    ts.flatMap(Self.parseIso8601)
                )
            }
        }

        for line in Self.readRunLogPrefixLines(url: url) {
            applyLine(line)
        }
        for line in Self.readRunLogSuffixLines(url: url) {
            applyLine(line)
        }

        guard let kind else { return nil }
        if kind != "backup" && kind != "restore" && kind != "verify" { return nil }

        // The core holds LOCK_SH for the lifetime of its run writer. An exclusive,
        // nonblocking probe distinguishes active work from an abandoned historical log.
        // Re-read the tail while holding the lock in case run.finish raced the first read.
        var writerClosed = false
        if sawStart && !sawFinish, let handle = try? FileHandle(forReadingFrom: url) {
            if flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) == 0 {
                writerClosed = true
                for line in Self.readRunLogSuffixLines(url: url) { applyLine(line) }
                flock(handle.fileDescriptor, LOCK_UN)
            }
            try? handle.close()
        }
        if sawStart && !sawFinish {
            if let legacyFailure {
                status = "failed"
                errorCode = legacyFailure.code
                errorReason = legacyFailure.reason
                finishedAt = legacyFailure.at
            } else if writerClosed {
                status = "interrupted"
                errorCode = "task.interrupted"
            } else {
                status = "running"
            }
            if let startedAt {
                let end = finishedAt ?? (writerClosed ? lastObservedAt ?? startedAt : Date())
                durationSeconds = max(0, end.timeIntervalSince(startedAt))
            }
        }

        return RunLogSummary(
            id: url.lastPathComponent,
            runId: runId,
            kind: kind,
            targetId: targetId,
            endpointId: endpointId,
            sourcePath: sourcePath,
            snapshotId: snapshotId,
            status: status,
            errorCode: errorCode,
            durationSeconds: durationSeconds,
            startedAt: startedAt,
            finishedAt: finishedAt,
            logURL: url,
            bytesUploaded: bytesUploaded,
            bytesDeduped: bytesDeduped,
            bytesWritten: bytesWritten,
            bytesChecked: bytesChecked,
            filesRestored: filesRestored,
            chunksDownloaded: chunksDownloaded,
            chunksChecked: chunksChecked,
            ignoreRuleFiles: ignoreRuleFiles,
            ignoreInvalidRules: ignoreInvalidRules,
            errorReason: errorReason
        )
    }

    private static func readRunLogPrefixLines(url: URL, maxBytes: Int = 64 * 1024) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes) else { return [] }
        return decodeRunLogLines(data, dropFirstPartialLine: false)
    }

    private static func readRunLogSuffixLines(url: URL, maxBytes: Int = 256 * 1024) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }

        guard let fileSize = try? handle.seekToEnd() else { return [] }
        let readCount = min(UInt64(maxBytes), fileSize)
        guard readCount > 0 else { return [] }

        let startOffset = fileSize - readCount
        let dropFirstPartialLine: Bool = {
            guard startOffset > 0 else { return false }
            try? handle.seek(toOffset: startOffset - 1)
            let prefixByte = handle.readData(ofLength: 1).first
            return prefixByte != 0x0A && prefixByte != 0x0D
        }()

        try? handle.seek(toOffset: startOffset)
        let data = handle.readData(ofLength: Int(readCount))
        return decodeRunLogLines(data, dropFirstPartialLine: dropFirstPartialLine)
    }

    private static func decodeRunLogLines(_ data: Data, dropFirstPartialLine: Bool) -> [String] {
        let text = String(decoding: data, as: UTF8.self)
        var lines = text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)

        if dropFirstPartialLine, !lines.isEmpty {
            lines.removeFirst()
        }

        return lines
    }

    private static func parseIso8601(_ s: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: s) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: s)
    }

    private func writeConfigToml() throws {
        let path = configTomlPath()
        if let existing = try? String(contentsOf: path, encoding: .utf8) {
            if existing.contains("version = 2")
                || existing.contains("[[targets]]")
                || existing.contains("[[telegram_endpoints]]")
            {
                throw LegacyConfigWriteError.v2ConfigDetected
            }
        }

        let dir = configTomlPath().deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let apiId = Int(mtprotoApiId.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0

        let toml = """
        sources = [\(tomlStringArray([sourcePath].filter { !$0.isEmpty }))]

        [schedule]
        enabled = \(scheduleEnabled ? "true" : "false")
        kind = \(tomlString(scheduleKind))
        hourly_minute = 0
        daily_at = "02:00"
        timezone = "local"

        [retention]
        keep_last_snapshots = 7

        [chunking]
        min_bytes = 1048576
        avg_bytes = 4194304
        max_bytes = 10485760

        [telegram]
        mode = "mtproto"
        chat_id = \(tomlString(chatId))
        bot_token_key = "telegram.bot_token"

        [telegram.mtproto]
        api_id = \(apiId)
        api_hash_key = "telegram.mtproto.api_hash"
        session_key = "telegram.mtproto.session"

        [telegram.rate_limit]
        max_concurrent_uploads = 2
        min_delay_ms = 250
        """
        try toml.write(to: path, atomically: true, encoding: .utf8)
    }

    private func refreshSettings(withSecrets: Bool, completion: (() -> Void)? = nil) {
        let socketPath = controlSocketPath()
        let result: Result<ControlSettingsGetResponse, ControlRequestFailure> = ControlIPCClient.request(
            socketPath: socketPath,
            method: "settings.get"
        )
        guard case let .success(decoded) = result else {
            if case let .failure(error) = result {
                appendLog(
                    "ERROR: settings get failed: code=\(error.code) retryable=\(error.retryable)"
                )
                appendLog("message: \(error.message)")
            }
            if let fallback = readConfigTomlBasics() {
                appendLog("WARN: falling back to config.toml parsing")
                DispatchQueue.main.async {
                    if let first = fallback.sources.first {
                        self.sourcePath = first
                    }
                    self.scheduleEnabled = fallback.scheduleEnabled
                    self.scheduleKind = fallback.scheduleKind
                    self.chatId = fallback.chatId
                    self.mtprotoApiId = fallback.apiId > 0 ? String(fallback.apiId) : ""
                    self.updateTelegramStatus()
                    completion?()
                }
            } else {
                DispatchQueue.main.async { completion?() }
            }
            return
        }

        let settings = decoded.settings
        let selectedTarget = settings.targets.first
        let selectedEndpointId = selectedTarget?.endpoint_id ?? ""
        let selectedEndpoint = settings.telegram_endpoints.first {
            $0.id == selectedEndpointId
        }
        let selectedSourcePath = selectedTarget?.source_path ?? ""
        let chatId = selectedEndpoint?.chat_id ?? ""
        let apiIdNum = settings.telegram.mtproto.api_id
        let scheduleEnabled = settings.schedule.enabled
        let scheduleKind = settings.schedule.kind

        DispatchQueue.main.async {
            self.sourcePath = selectedSourcePath
            self.scheduleEnabled = scheduleEnabled
            self.scheduleKind = scheduleKind

            self.chatId = chatId
            self.mtprotoApiId = apiIdNum > 0 ? String(apiIdNum) : ""
            if withSecrets {
                if let secrets = decoded.secrets {
                    self.botTokenPresent =
                        secrets.telegramBotTokenPresentByEndpoint?[selectedEndpointId] ?? false
                    self.masterKeyPresent = secrets.masterKeyPresent ?? false
                    self.mtprotoApiHashPresent = secrets.telegramMtprotoApiHashPresent ?? false
                    self.mtprotoSessionPresent =
                        secrets.telegramMtprotoSessionPresentByEndpoint?[selectedEndpointId] ?? false
                    self.secretPresenceKnown = true
                } else {
                    // If secrets presence couldn't be fetched (e.g. Keychain locked / vault not available),
                    // keep it as "unknown" instead of falsely marking secrets as missing.
                    self.botTokenPresent = false
                    self.masterKeyPresent = false
                    self.mtprotoApiHashPresent = false
                    self.mtprotoSessionPresent = false
                    self.secretPresenceKnown = false
                }
            }
            if withSecrets {
                if !self.botTokenPresent || self.chatId.isEmpty {
                    self.telegramValidateOk = false
                    self.telegramValidateText = "Missing token / chat id"
                } else if apiIdNum <= 0 && !self.mtprotoApiHashPresent {
                    self.telegramValidateOk = false
                    self.telegramValidateText = "Missing api_id / api_hash"
                } else if apiIdNum <= 0 {
                    self.telegramValidateOk = false
                    self.telegramValidateText = "Missing api_id"
                } else if !self.mtprotoApiHashPresent {
                    self.telegramValidateOk = false
                    self.telegramValidateText = "Missing api_hash"
                } else if self.telegramValidateText == "Missing token / chat id"
                    || self.telegramValidateText == "Missing api_id / api_hash"
                    || self.telegramValidateText == "Missing api_id"
                    || self.telegramValidateText == "Missing api_hash"
                {
                    self.telegramValidateOk = nil
                    self.telegramValidateText = "Not validated"
                }
            } else {
                if self.chatId.isEmpty {
                    self.telegramValidateOk = false
                    self.telegramValidateText = "Missing chat id"
                } else if self.telegramValidateText == "Missing token / chat id" || self.telegramValidateText == "Missing chat id" {
                    self.telegramValidateOk = nil
                    self.telegramValidateText = "Not validated"
                }
            }
            if self.secretPresenceKnown {
                if self.botTokenPresent && self.botTokenDraft.isEmpty {
                    self.botTokenDraft = Self.maskedTokenPlaceholder()
                    self.botTokenDraftIsMasked = true
                }
                if !self.botTokenPresent && self.botTokenDraftIsMasked {
                    self.botTokenDraft = ""
                    self.botTokenDraftIsMasked = false
                }
                if self.mtprotoApiHashPresent && self.mtprotoApiHashDraft.isEmpty {
                    self.mtprotoApiHashDraft = Self.maskedTokenPlaceholder()
                    self.mtprotoApiHashDraftIsMasked = true
                }
                if !self.mtprotoApiHashPresent && self.mtprotoApiHashDraftIsMasked {
                    self.mtprotoApiHashDraft = ""
                    self.mtprotoApiHashDraftIsMasked = false
                }
            }
            self.updateTelegramStatus()
            completion?()
        }
    }

	    func openSettingsWindow() {
	        DispatchQueue.main.async {
	            let window: NSWindow
	            if let existing = self.settingsWindow {
	                window = existing
	            } else {
                let root = SettingsWindowRootView()
                    .environment(\.appRuntime, self)
                    .environmentObject(self.settingsStore)
                    .environmentObject(self.taskPresentationStore)
                    .environmentObject(self.diagnosticsStore)
                    .appAppearanceOverride(self.appearanceOverride)
                let controller = NSHostingController(rootView: root)
                controller.view.wantsLayer = true
                controller.view.layer?.backgroundColor = NSColor.clear.cgColor
	                let w = NSWindow(contentViewController: controller)
	                w.title = "Settings"
	                w.titleVisibility = .hidden
	                if #available(macOS 11.0, *) {
	                    w.toolbarStyle = .automatic
	                }
	                let fixedWidth: CGFloat = 820
	                w.setContentSize(NSSize(width: fixedWidth, height: 560))
	                // Keep a consistent top bar layout: allow vertical resize, lock width.
	                w.minSize = NSSize(width: fixedWidth, height: 520)
	                w.maxSize = NSSize(width: fixedWidth, height: 2000)
	                w.styleMask.insert([.titled, .closable, .miniaturizable, .resizable])
	                w.isReleasedWhenClosed = false
	                w.center()
	                self.configureSettingsWindowIfNeeded(w)
	                self.settingsWindow = w
	                window = w
	            }

	            self.configureSettingsWindowIfNeeded(window)
	            self.presentPersistentWindow(window, id: "settings")
	            NotificationCenter.default.post(name: .settingsWindowRequested, object: nil)
	        }
	    }

	    private func configureSettingsWindowIfNeeded(_ window: NSWindow) {
	        if window.isOpaque {
	            window.isOpaque = false
	        }
	        if window.backgroundColor != .clear {
	            window.backgroundColor = .clear
	        }
	        if !window.styleMask.contains(.fullSizeContentView) {
	            window.styleMask.insert(.fullSizeContentView)
	        }
        appearanceOverride.apply(to: window)
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true

	        // Lock Settings window width (only allow vertical resizing).
	        let fixedWidth: CGFloat = 820
	        if window.minSize.width != fixedWidth || window.maxSize.width != fixedWidth {
	            window.minSize = NSSize(width: fixedWidth, height: window.minSize.height)
	            window.maxSize = NSSize(width: fixedWidth, height: max(window.maxSize.height, 2000))
	        }

	        if let contentView = window.contentView {
	            contentView.wantsLayer = true
	            contentView.layer?.backgroundColor = NSColor.clear.cgColor
	        }
	    }

	    func mainWindowDestination(for target: StatusTarget) -> MainWindowDestination {
            if let task = activeTask,
               task.state == "running",
               task.targetId == target.targetId
            {
                return .activeRun(targetId: target.targetId, taskId: task.id)
            }
            if target.state == "running", let taskId = target.activeTask?.taskId {
                return .activeRun(targetId: target.targetId, taskId: taskId)
            }
            if let runId = target.lastRun?.runId {
                return .completedRun(targetId: target.targetId, runId: runId)
            }
            return .target(targetId: target.targetId)
        }

	    func openMainWindow(destination: MainWindowDestination? = nil) {
	        if let destination {
                // Prime the data source before publishing the request so an existing window
                // cannot consume a missing-log request before refresh has entered flight.
                if UIDemo.isMainWindow {
                    installUIDemoDataIfNeeded()
                } else {
                    refreshRunHistory()
                }
                mainWindowNavigationStore.submit(destination)
                closePopoverForTargetNavigation?()
            }
	        DispatchQueue.main.async {
	            if UIDemo.isMainWindow {
	                self.installUIDemoDataIfNeeded()
	            } else {
	                self.ensureDaemonRunning()
	                self.ensureStatusStreamRunning()
	                self.refresh()
	                self.refreshRunHistory()
	            }

	            let window: NSWindow
	            if let existing = self.mainWindow {
	                window = existing
	            } else {
                let root = MainWindowRootView()
                    .environment(\.appRuntime, self)
                    .environmentObject(self.statusStore)
                    .environmentObject(self.runHistoryStore)
                    .environmentObject(self.taskPresentationStore)
                    .environmentObject(self.diagnosticsStore)
                    .environmentObject(self.mainWindowNavigationStore)
                    .appAppearanceOverride(self.appearanceOverride)
                let controller = NSHostingController(rootView: root)
                controller.view.wantsLayer = true
                controller.view.layer?.backgroundColor = NSColor.clear.cgColor
                let w = NSWindow(contentViewController: controller)
	                w.title = "TelevyBackup"
	                w.titleVisibility = .hidden
	                if #available(macOS 11.0, *) {
	                    w.toolbarStyle = .automatic
	                }
	                w.setContentSize(NSSize(width: 980, height: 640))
	                // Match the SwiftUI root's minimum content size; minSize
	                // includes window chrome and would leave a shorter viewport.
	                w.contentMinSize = NSSize(width: 860, height: 520)
	                w.maxSize = NSSize(width: 1600, height: 1200)
	                w.styleMask.insert([.titled, .closable, .miniaturizable, .resizable])
	                w.isReleasedWhenClosed = false
	                w.center()
	                if UIDemo.isMainWindow, let screen = NSScreen.screens.first {
	                    let visibleFrame = screen.visibleFrame
	                    let origin = NSPoint(
	                        x: visibleFrame.midX - (w.frame.width / 2),
	                        y: visibleFrame.midY - (w.frame.height / 2)
	                    )
	                    w.setFrameOrigin(origin)
	                }
	                self.configureMainWindowIfNeeded(w)
	                self.mainWindow = w
	                window = w
	            }

	            self.configureMainWindowIfNeeded(window)
	            self.presentPersistentWindow(window, id: "main")
	        }
	    }

	    private func configureMainWindowIfNeeded(_ window: NSWindow) {
	        if !window.isOpaque {
	            window.isOpaque = true
	        }
	        if window.backgroundColor != .windowBackgroundColor {
	            window.backgroundColor = .windowBackgroundColor
	        }
        appearanceOverride.apply(to: window)
    }

    func reportSnapshotAccessRegistrationFailure(_ message: String) {
        appendLog("WARN: Snapshot Access registration unavailable: \(message)")
        appendStatusActivity("Snapshot Access registration failed: \(message)")
        showToast("Snapshot Access unavailable", isError: true)
    }

    private func appendLog(_ line: String) {
        let trimmed = sanitizeLogLine(line.trimmingCharacters(in: .newlines))
        guard !trimmed.isEmpty else { return }
        appendFileLog(trimmed)
    }

    private func sanitizeLogLine(_ line: String) -> String {
        // Redact any api.telegram.org URL segment to avoid leaking secrets.
        // Keep the rest of the line intact (e.g., JSON stderr) by replacing only the URL substring.
        let patterns = [
            #"https?://api\.telegram\.org[^\s"'()\[\]{}<>,]+"#,
            #"api\.telegram\.org(?=[/\?])[^\s"'()\[\]{}<>,]+"#,
        ]

        var out = line
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(out.startIndex..<out.endIndex, in: out)
            out = re.stringByReplacingMatches(in: out, range: range, withTemplate: "[redacted_url]")
        }
        return out
    }

    private func uiLogFileURL() -> URL {
        logDirURL().appendingPathComponent("ui.log")
    }

    private func appendFileLog(_ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        let line = "\(ts) \(message)\n"
        let url = uiLogFileURL()
        fileLogQueue.async {
            do {
                let dir = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: url.path) {
                    try Data().write(to: url, options: .atomic)
                }
                let handle = try FileHandle(forWritingTo: url)
                try handle.seekToEnd()
                if let data = line.data(using: .utf8) {
                    try handle.write(contentsOf: data)
                }
                try handle.close()
            } catch {
                DispatchQueue.main.async {
                    if !self.didShowUiLogWriteErrorToast {
                        self.didShowUiLogWriteErrorToast = true
                        self.showToast("Failed to write ui.log", isError: true)
                    }
                }
            }
        }
    }

    private func parseJsonObject(_ output: String) -> [String: Any]? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            return obj
        }
        for line in trimmed.split(separator: "\n").reversed() {
            let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { continue }
            if let data = s.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            {
                return obj
            }
        }
        return nil
    }

    private struct ConfigBasics {
        let sources: [String]
        let scheduleEnabled: Bool
        let scheduleKind: String
        let chatId: String
        let apiId: Int
    }

    private func readConfigTomlBasics() -> ConfigBasics? {
        let path = configTomlPath()
        guard let text = try? String(contentsOf: path, encoding: .utf8) else { return nil }

        var section: String? = nil
        var sources: [String] = []
        var scheduleEnabled: Bool = false
        var scheduleKind: String = "hourly"
        var chatId: String = ""
        var apiId: Int = 0

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                let name = line.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
                section = name.isEmpty ? nil : String(name)
                continue
            }

            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)

            if section == nil && key == "sources" {
                if value.hasPrefix("[") && value.hasSuffix("]") {
                    let inner = value.dropFirst().dropLast()
                    let parts = inner.split(separator: ",")
                    sources = parts.compactMap { part in
                        let v = part.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard v.hasPrefix("\"") && v.hasSuffix("\"") else { return nil }
                        return String(v.dropFirst().dropLast())
                    }
                }
                continue
            }

            if section == "schedule" {
                if key == "enabled" {
                    scheduleEnabled = (value == "true")
                } else if key == "kind" {
                    if value.hasPrefix("\"") && value.hasSuffix("\"") {
                        scheduleKind = String(value.dropFirst().dropLast())
                    }
                }
                continue
            }

            if section == "telegram" {
                if key == "chat_id" {
                    if value.hasPrefix("\"") && value.hasSuffix("\"") {
                        chatId = String(value.dropFirst().dropLast())
                    }
                }
                continue
            }

            if section == "telegram.mtproto" {
                if key == "api_id" {
                    apiId = Int(value) ?? 0
                }
                continue
            }
        }

        return ConfigBasics(
            sources: sources,
            scheduleEnabled: scheduleEnabled,
            scheduleKind: scheduleKind,
            chatId: chatId,
            apiId: apiId
        )
    }

    func runCommandCapture(
        exe: String,
        args: [String],
        stdin: String? = nil,
        timeoutSeconds: Double? = nil,
        env: [String: String] = [:],
        applyProductEnvironment: Bool = true
    ) -> (stdout: String, stderr: String, status: Int32, reason: Process.TerminationReason) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: exe)
        task.arguments = args
        let baseEnvironment = CommandEnvironmentSelection.resolve(
            applyProductEnvironment: applyProductEnvironment,
            processEnvironment: ProcessInfo.processInfo.environment,
            productEnvironment: { televybackupToolEnv() }
        )
        task.environment = baseEnvironment.merging(env) { _, rhs in rhs }

        let out = Pipe()
        let err = Pipe()
        task.standardOutput = out
        task.standardError = err

        if let stdin {
            let input = Pipe()
            task.standardInput = input
            input.fileHandleForWriting.write(stdin.data(using: .utf8) ?? Data())
            try? input.fileHandleForWriting.close()
        }

        // Drain stdout/stderr concurrently while the subprocess runs.
        // Otherwise, a chatty subprocess can block on a full pipe buffer, and `waitUntilExit()`
        // will hang until our timeout kills the process (leading to truncated output).
        var stdoutData = Data()
        var stderrData = Data()
        let drainGroup = DispatchGroup()

        var status: Int32 = 1
        var reason: Process.TerminationReason = .exit

        do {
            try task.run()
            registerGUIOwnedProcess(task)
            defer { unregisterGUIOwnedProcess(task) }

            // Close our copies of the write ends so the drainers can observe EOF when the child exits.
            out.fileHandleForWriting.closeFile()
            err.fileHandleForWriting.closeFile()

            drainGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                stdoutData = out.fileHandleForReading.readDataToEndOfFile()
                drainGroup.leave()
            }
            drainGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                stderrData = err.fileHandleForReading.readDataToEndOfFile()
                drainGroup.leave()
            }

            if let timeoutSeconds {
                let pid = task.processIdentifier
                DispatchQueue.global(qos: .userInitiated)
                    .asyncAfter(deadline: .now() + timeoutSeconds) {
                        guard task.isRunning, task.processIdentifier == pid else { return }
                        self.appendLog("ERROR: command timed out after \(Int(timeoutSeconds))s")
                        task.terminate()
                        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 2.0) {
                            guard task.isRunning, task.processIdentifier == pid else { return }
                            _ = kill(pid_t(pid), SIGKILL)
                        }
                }
            }

            task.waitUntilExit()
            status = task.terminationStatus
            reason = task.terminationReason
            drainGroup.wait()
        } catch {
            return ("", "\(error)", 1, .exit)
        }

        let stdout = String(decoding: stdoutData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let stderr = String(decoding: stderrData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return (stdout, stderr, status, reason)
    }

    private func handleOutputLine(_ line: String) {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            appendLog(line)
            return
        }

        if let type = obj["type"] as? String, type == "status.snapshot" {
            if let snap = try? JSONDecoder().decode(StatusSnapshot.self, from: data) {
                DispatchQueue.main.async { self.applyStatusSnapshot(snap) }
            }
            return
        }

        appendLog(line)

        if let code = obj["code"] as? String {
            DispatchQueue.main.async {
                self.lastRunErrorCode = code
            }
            return
        }

        guard let type = obj["type"] as? String else { return }

        if type == "task.progress" {
            let taskId = obj["taskId"] as? String ?? ""
            let phase = obj["phase"] as? String ?? "running"
            DispatchQueue.main.async {
                let filesTotal = (obj["filesTotal"] as? NSNumber)?.int64Value
                let filesDone = (obj["filesDone"] as? NSNumber)?.int64Value
                let sourceFilesTotal = (obj["sourceFilesTotal"] as? NSNumber)?.int64Value
                let sourceBytesTotal = (obj["sourceBytesTotal"] as? NSNumber)?.int64Value
                let sourceBytesNeedUploadTotal =
                    (obj["sourceBytesNeedUploadTotal"] as? NSNumber)?.int64Value
                let chunksTotal = (obj["chunksTotal"] as? NSNumber)?.int64Value
                let chunksDone = (obj["chunksDone"] as? NSNumber)?.int64Value
                let bytesRead = (obj["bytesRead"] as? NSNumber)?.int64Value
                let uploadBytesTotal = (obj["uploadBytesTotal"] as? NSNumber)?.int64Value
                let bytesUploadedConfirmed =
                    (obj["bytesUploadedConfirmed"] as? NSNumber)?.int64Value
                let bytesUploadedSource = (obj["bytesUploadedSource"] as? NSNumber)?.int64Value
                let bytesUploaded = (obj["bytesUploaded"] as? NSNumber)?.int64Value
                let bytesDownloaded = (obj["bytesDownloaded"] as? NSNumber)?.int64Value
                let bytesDeduped = (obj["bytesDeduped"] as? NSNumber)?.int64Value

                self.phase = phase
                self.currentBytesUploaded = bytesUploaded ?? bytesUploadedSource ?? 0
                self.currentBytesDeduped = bytesDeduped ?? 0

                if taskId.isEmpty { return }

                let now = Date()
                var task = self.activeTask
                if task?.id != taskId {
                    task = ActiveTask(
                        id: taskId,
                        kind: self.lastTaskKind ?? "task",
                        state: "running",
                        targetId: nil,
                        snapshotId: nil,
                        progress: nil,
                        startedAt: now,
                        updatedAt: now,
                        error: nil
                    )
                }

                task?.state = "running"
                task?.updatedAt = now
                task?.progress = StatusProgress(
                    phase: phase,
                    sourceFilesTotal: sourceFilesTotal,
                    sourceBytesTotal: sourceBytesTotal,
                    sourceBytesNeedUploadTotal: sourceBytesNeedUploadTotal,
                    filesTotal: filesTotal,
                    filesDone: filesDone,
                    chunksTotal: chunksTotal,
                    chunksDone: chunksDone,
                    bytesRead: bytesRead,
                    uploadBytesTotal: uploadBytesTotal,
                    bytesUploadedConfirmed: bytesUploadedConfirmed,
                    bytesUploadedSource: bytesUploadedSource,
                    bytesUploaded: bytesUploaded,
                    bytesDownloaded: bytesDownloaded,
                    bytesDeduped: bytesDeduped
                )
                self.activeTask = task

                if let tid = task?.targetId, !tid.isEmpty {
                    if bytesUploaded != nil || bytesDownloaded != nil {
                        self.updateRateSample(targetId: tid, uploaded: bytesUploaded, downloaded: bytesDownloaded)
                    }
                }
            }
            return
        }

        if type == "task.state" {
            let taskId = obj["taskId"] as? String ?? ""
            let state = obj["state"] as? String ?? ""
            let kind = obj["kind"] as? String ?? ""
            let targetId = (obj["targetId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let snapshotId = (obj["snapshotId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let errorObj = obj["error"] as? [String: Any]
            let errorCode = (errorObj?["code"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let errorMessage = (errorObj?["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let taskError = errorCode.map { ActiveTaskError(code: $0, message: errorMessage) }

            DispatchQueue.main.async {
                self.lastTaskKind = kind
                self.lastTaskState = state

                if !taskId.isEmpty {
                    let now = Date()
                    var task = self.activeTask
                    if task?.id != taskId {
                        task = ActiveTask(
                            id: taskId,
                            kind: kind.isEmpty ? "task" : kind,
                            state: state.isEmpty ? "running" : state,
                            targetId: targetId,
                            snapshotId: snapshotId,
                            progress: nil,
                            startedAt: now,
                            updatedAt: now,
                            error: nil
                        )
                    }
                    if !kind.isEmpty { task?.kind = kind }
                    if !state.isEmpty { task?.state = state }
                    if let targetId { task?.targetId = targetId }
                    if let snapshotId { task?.snapshotId = snapshotId }
                    task?.updatedAt = now

                    if state == "running" {
                        task?.startedAt = now
                        task?.progress = nil
                        task?.error = nil
                    } else if state == "failed" {
                        if let taskError {
                            task?.error = taskError
                            self.lastRunErrorCode = taskError.code
                        }
                    }

                    self.activeTask = task

                    if state == "succeeded" || state == "failed" || state == "cancelled" {
                        let finishedId = taskId
                        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) {
                            if self.activeTask?.id == finishedId && (self.activeTask?.state ?? "") != "running" {
                                self.activeTask = nil
                            }
                        }
                    }
                }

                if state == "running" {
                    self.isRunning = true
                    self.phase = kind
                    self.currentBytesUploaded = 0
                    self.currentBytesDeduped = 0
                    self.taskStartedAt = Date()
                    self.lastRunOk = nil
                    self.lastRunErrorCode = nil
                    // A run log file is created at task start; refresh so the UI surfaces the
                    // in-progress entry immediately (without waiting for completion).
                    self.refreshRunHistory()
                } else {
                    self.isRunning = false
                    self.phase = "idle"
                    self.taskStartedAt = nil
                }
            }

            if state == "succeeded",
               let result = obj["result"] as? [String: Any]
            {
                let bytesUploaded = (result["bytesUploaded"] as? NSNumber)?.int64Value ?? 0
                let bytesDeduped = (result["bytesDeduped"] as? NSNumber)?.int64Value ?? 0
                let duration = (result["durationSeconds"] as? NSNumber)?.doubleValue ?? 0
                DispatchQueue.main.async {
                    self.lastRunOk = true
                    self.lastRunErrorCode = nil
                    self.lastBytesUploaded = bytesUploaded
                    self.lastBytesDeduped = bytesDeduped
                    self.lastDurationSeconds = duration
                    self.lastRunAt = Date()
                    self.currentBytesUploaded = bytesUploaded
                    self.currentBytesDeduped = bytesDeduped
                }
                if kind == "backup" {
                    refreshSettings(withSecrets: false)
                }
                showToast(kind == "restore" ? "Restore complete" : (kind == "verify" ? "Verify complete" : "Backup complete"), isError: false)
                refreshRunHistory()
            } else if state == "failed" {
                DispatchQueue.main.async {
                    self.lastRunOk = false
                    self.lastRunAt = Date()
                }
                let suffix = errorCode.map { " (\($0))" } ?? ""
                showToast(
                    kind == "restore"
                        ? "Restore failed\(suffix)"
                        : (kind == "verify" ? "Verify failed\(suffix)" : "Backup failed\(suffix)"),
                    isError: true
                )
                refreshRunHistory()
            }
        }
    }

    func showToast(_ text: String, isError: Bool) {
        DispatchQueue.main.async {
            self.toastText = text
            self.toastIsError = isError
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            if self.toastText == text {
                self.toastText = nil
            }
        }
    }

    private func recordLocalTaskFailure(kind: String, errorCode: String) {
        let now = Date()
        let runningTask = activeTask?.state == "running" ? activeTask : nil
        let taskId = runningTask?.id ?? "local-\(UUID().uuidString)"
        activeTask = ActiveTask(
            id: taskId,
            kind: runningTask?.kind ?? kind,
            state: "failed",
            targetId: runningTask?.targetId,
            snapshotId: runningTask?.snapshotId,
            progress: runningTask?.progress,
            startedAt: runningTask?.startedAt ?? now,
            updatedAt: now,
            error: ActiveTaskError(code: errorCode, message: nil)
        )
        lastTaskKind = kind
        lastTaskState = "failed"
        lastRunErrorCode = errorCode

        DispatchQueue.main.asyncAfter(deadline: .now() + MenuBarFailureLatch.duration) {
            guard self.activeTask?.id == taskId, self.activeTask?.state == "failed" else { return }
            self.activeTask = nil
        }
    }

    private func runProcess(
        exe: String,
        args: [String],
        stdin: String? = nil,
        timeoutSeconds: Double? = nil,
        onTimeout: (() -> Void)? = nil,
        updateTaskState: Bool = true,
        onExit: ((Int32) -> Void)? = nil
    ) {
        let eventTaskKind = updateTaskState
            ? MenuBarLocalTask.eventTaskKind(commandArguments: args)
            : nil
        if updateTaskState {
            DispatchQueue.main.async {
                self.isRunning = true
                self.phase = "running"
                self.lastTaskKind = nil
                self.lastTaskState = nil
            }
        }
        appendLog("$ \(exe) \(args.joined(separator: " "))")

        let task = Process()
        task.executableURL = URL(fileURLWithPath: exe)
        task.arguments = args
        task.environment = televybackupToolEnv()

        let out = Pipe()
        let err = Pipe()
        task.standardOutput = out
        task.standardError = err

        if let stdin {
            let input = Pipe()
            task.standardInput = input
            input.fileHandleForWriting.write(stdin.data(using: .utf8) ?? Data())
            try? input.fileHandleForWriting.close()
        }

        let bufLock = NSLock()
        var stdoutBuf = ""
        var stderrBuf = ""

        out.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { return }
            bufLock.lock()
            stdoutBuf += String(decoding: data, as: UTF8.self)
            var lines: [String] = []
            while let idx = stdoutBuf.firstIndex(of: "\n") {
                let line = String(stdoutBuf[..<idx])
                stdoutBuf.removeSubrange(...idx)
                lines.append(line)
            }
            bufLock.unlock()
            for line in lines {
                self.handleOutputLine(line)
            }
        }
        err.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { return }
            bufLock.lock()
            stderrBuf += String(decoding: data, as: UTF8.self)
            var lines: [String] = []
            while let idx = stderrBuf.firstIndex(of: "\n") {
                let line = String(stderrBuf[..<idx])
                stderrBuf.removeSubrange(...idx)
                lines.append(line)
            }
            bufLock.unlock()
            for line in lines {
                self.handleOutputLine(line)
            }
        }

        DispatchQueue.global(qos: .userInitiated).async {
            var status: Int32 = 1
            do {
                try task.run()
                self.registerGUIOwnedProcess(task)
                defer { self.unregisterGUIOwnedProcess(task) }

                if updateTaskState, args.contains("--events") {
                    // Surface the run log row early (run.start is written at the beginning of the task).
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        self.refreshRunHistory()
                    }
                }

                if let timeoutSeconds {
                    let pid = task.processIdentifier
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeoutSeconds) {
                        guard task.isRunning, task.processIdentifier == pid else { return }
                        self.handleOutputLine("ERROR: process timed out after \(Int(timeoutSeconds))s")
                        if let onTimeout {
                            DispatchQueue.main.async { onTimeout() }
                        }
                        task.terminate()
                        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 2.0) {
                            guard task.isRunning, task.processIdentifier == pid else { return }
                            _ = kill(pid_t(pid), SIGKILL)
                        }
                    }
                }

                task.waitUntilExit()
                status = task.terminationStatus
            } catch {
                self.handleOutputLine("ERROR: failed to run process: \(error)")
            }
            // Stop streaming, read remaining output, and drain buffered lines BEFORE deciding whether
            // to show a generic failure toast (prevents duplicate failure toasts).
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil

            let outRest = out.fileHandleForReading.readDataToEndOfFile()
            let errRest = err.fileHandleForReading.readDataToEndOfFile()

            bufLock.lock()
            if !outRest.isEmpty { stdoutBuf += String(decoding: outRest, as: UTF8.self) }
            if !errRest.isEmpty { stderrBuf += String(decoding: errRest, as: UTF8.self) }
            let stdoutRemaining = stdoutBuf
            let stderrRemaining = stderrBuf
            stdoutBuf = ""
            stderrBuf = ""
            bufLock.unlock()

            for line in stdoutRemaining.split(separator: "\n", omittingEmptySubsequences: true) {
                self.handleOutputLine(String(line))
            }
            for line in stderrRemaining.split(separator: "\n", omittingEmptySubsequences: true) {
                self.handleOutputLine(String(line))
            }

            // Ensure any queued `handleOutputLine` UI updates have been applied.
            DispatchQueue.main.sync {}

            DispatchQueue.main.async {
                if updateTaskState {
                    self.isRunning = false
                    self.phase = "idle"
                    if status != 0 {
                        let receivedTaskFailure = self.lastTaskState == "failed"
                        self.lastRunOk = false
                        self.lastBytesUploaded = self.currentBytesUploaded
                        self.lastBytesDeduped = self.currentBytesDeduped
                        if let startedAt = self.taskStartedAt {
                            self.lastDurationSeconds = Date().timeIntervalSince(startedAt)
                        }
                        self.lastRunAt = Date()
                        self.taskStartedAt = nil
                        if !receivedTaskFailure, let eventTaskKind {
                            self.recordLocalTaskFailure(
                                kind: eventTaskKind,
                                errorCode: "task.process_failed"
                            )
                        }
                        if !receivedTaskFailure {
                            let k = eventTaskKind ?? self.lastTaskKind ?? "task"
                            self.showToast("\(k.capitalized) failed", isError: true)
                        }
                    }
                }
            }
            if let onExit {
                DispatchQueue.main.async { onExit(status) }
            }
        }
    }

    func triggerBackupNowAllEnabled() {
        enqueueBackup(targetIds: [], allEnabled: true)
    }

    func triggerMenuBackupNowAllEnabled() {
        enqueueBackup(targetIds: [], allEnabled: true, revealFailureInPopover: true)
    }

    func triggerMenuStopBackup() {
        stopBackup(revealFailureInPopover: true)
    }

    func triggerBackupPrimaryAction() {
        switch backupButtonState() {
        case .idle:
            triggerBackupNowAllEnabled()
        case .stop:
            stopBackup()
        case .starting, .stopping:
            break
        }
    }

    func backupButtonState() -> BackupRequestButtonState {
        TargetPresentation.backupButtonState(
            snap: statusStore.snapshot,
            backupRequest: backupRequest,
            backupStopRequest: backupStopRequest
        )
    }

    func canEnqueueBackup() -> Bool {
        backupButtonState() == .idle
    }

    private func enqueueBackup(
        targetIds: [String],
        allEnabled: Bool,
        revealFailureInPopover: Bool = false
    ) {
        guard canEnqueueBackup() else { return }
        guard let cli = cliPath() else {
            recordLocalTaskFailure(kind: "backup", errorCode: "cli.not_found")
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            showToast("Backup could not start", isError: true)
            if revealFailureInPopover {
                reportMenuQuickActionError("Backup could not start")
            }
            return
        }

        let requestedTargetIds: Set<String> = allEnabled
            ? Set((statusStore.snapshot?.targets ?? []).filter(\.enabled).map(\.targetId))
            : Set(targetIds)
        backupRequest = BackupRequestPresentation(
            targetIds: requestedTargetIds,
            batchId: nil,
            phase: .starting,
            startedAt: Date()
        )
        guard ensureDaemonRunning() else {
            backupRequest = nil
            recordLocalTaskFailure(kind: "backup", errorCode: "daemon.unavailable")
            appendLog("ERROR: backup enqueue failed: daemon IPC was not ready")
            appendStatusActivity("Backup enqueue failed")
            showToast("Backup could not start: daemon unavailable", isError: true)
            if revealFailureInPopover {
                reportMenuQuickActionError("Backup could not start: daemon unavailable")
            }
            return
        }

        DispatchQueue.global(qos: .utility).async {
            var args = ["--json", "backup", "enqueue"]
            if allEnabled {
                args.append("--all-enabled")
            } else {
                for targetId in targetIds {
                    args.append(contentsOf: ["--target-id", targetId])
                }
            }
            let result = self.runCommandCapture(exe: cli, args: args, timeoutSeconds: 180.0)

            DispatchQueue.main.async {
                guard self.backupRequest?.phase == .starting else { return }
                guard result.status == 0,
                      let data = result.stdout.data(using: .utf8),
                      let response = try? JSONDecoder().decode(BackupEnqueueResponse.self, from: data)
                else {
                    let error = self.backupEnqueueErrorMessage(stderr: result.stderr)
                    self.recordLocalTaskFailure(kind: "backup", errorCode: "backup.enqueue_failed")
                    self.appendLog("ERROR: backup enqueue failed: exit=\(result.status) reason=\(result.reason.rawValue) \(result.stderr.prefix(2000))")
                    self.appendStatusActivity("Backup enqueue failed")
                    self.backupRequest = nil
                    self.showToast(error, isError: true)
                    if revealFailureInPopover {
                        self.reportMenuQuickActionError(error)
                    }
                    return
                }

                self.backupRequest = BackupRequestPresentation(
                    targetIds: Set(response.targetIds),
                    batchId: response.batchId,
                    phase: .awaitingDaemonSnapshot,
                    startedAt: Date()
                )
                self.appendStatusActivity("Backup batch \(response.disposition): \(response.batchId)")
                self.showToast(response.disposition == "coalesced" ? "Backup request merged" : "Backup queued", isError: false)
                if self.backupRequest?.isObserved(in: self.statusStore.snapshot) == true {
                    self.backupRequest = nil
                } else {
                    self.expireUnobservedBackupRequest(batchId: response.batchId)
                }
            }
        }
    }

    private func stopBackup(revealFailureInPopover: Bool = false) {
        guard backupButtonState() == .stop else { return }
        guard let cli = cliPath() else {
            appendLog("ERROR: televybackup not found (set TELEVYBACKUP_CLI_PATH or install it)")
            showToast("Backup could not stop", isError: true)
            if revealFailureInPopover {
                reportMenuQuickActionError("Backup could not stop")
            }
            return
        }

        backupStopRequest = BackupStopPresentation(startedAt: Date())
        DispatchQueue.global(qos: .utility).async {
            let result = self.runCommandCapture(
                exe: cli,
                args: ["--json", "backup", "stop"],
                timeoutSeconds: 15.0
            )

            DispatchQueue.main.async {
                guard self.backupStopRequest != nil else { return }
                guard result.status == 0,
                      let data = result.stdout.data(using: .utf8),
                      let response = try? JSONDecoder().decode(BackupStopResponse.self, from: data)
                else {
                    self.backupStopRequest = nil
                    self.appendLog("ERROR: backup stop failed: exit=\(result.status) reason=\(result.reason.rawValue) \(result.stderr.prefix(2000))")
                    self.appendStatusActivity("Backup stop failed")
                    let error = self.backupControlErrorMessage(stderr: result.stderr, fallback: "Backup could not stop")
                    self.showToast(error, isError: true)
                    if revealFailureInPopover {
                        self.reportMenuQuickActionError(error)
                    }
                    return
                }

                self.backupRequest = nil
                self.appendStatusActivity(
                    "Backup stop requested (active=\(response.cancellationRequested), queued=\(response.clearedTargetIds.count))"
                )
                if let snapshot = self.statusStore.snapshot,
                   !TargetPresentation.hasBackupInProgress(snap: snapshot)
                {
                    self.backupStopRequest = nil
                    self.showToast("Backup stopped", isError: false)
                } else {
                    self.showToast("Stopping backup", isError: false)
                    self.expireBackupStopRequest()
                }
            }
        }
    }

    private func reconcileBackupRequest(with snapshot: StatusSnapshot) {
        guard let request = backupRequest, request.batchId != nil else { return }
        if request.isObserved(in: snapshot) {
            backupRequest = nil
        }
    }

    private func reconcileBackupStopRequest(with snapshot: StatusSnapshot) {
        guard backupStopRequest != nil, !TargetPresentation.hasBackupInProgress(snap: snapshot) else {
            return
        }
        backupStopRequest = nil
        showToast("Backup stopped", isError: false)
    }

    private func expireUnobservedBackupRequest(batchId: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
            guard self.backupRequest?.batchId == batchId else { return }
            self.backupRequest = nil
            self.appendLog("ERROR: backup batch \(batchId) was not observed in daemon status")
            self.showToast("Backup request was not confirmed", isError: true)
        }
    }

    private func expireBackupStopRequest() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 15.0) {
            guard self.backupStopRequest != nil else { return }
            self.backupStopRequest = nil
            self.appendLog("WARN: backup stop has not completed after 15 seconds")
            self.showToast("Backup is still stopping", isError: true)
        }
    }

    private func backupEnqueueErrorMessage(stderr: String) -> String {
        backupControlErrorMessage(stderr: stderr, fallback: "Backup could not start")
    }

    private func backupControlErrorMessage(stderr: String, fallback: String) -> String {
        let lines = stderr.split(separator: "\n", omittingEmptySubsequences: true)
        for line in lines.reversed() {
            if let data = String(line).data(using: .utf8),
               let error = try? JSONDecoder().decode(CommandErrorEnvelope.self, from: data)
            {
                return error.message ?? fallback
            }
        }
        return fallback
    }
}

private func tomlString(_ s: String) -> String {
    "\"\(s.replacingOccurrences(of: "\"", with: "\\\""))\""
}

private func tomlStringArray(_ items: [String]) -> String {
    items.map(tomlString).joined(separator: ", ")
}

func formatBytes(_ bytes: Int64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = Double(bytes)
    var idx = 0
    while value >= 1024 && idx < units.count - 1 {
        value /= 1024
        idx += 1
    }
    if idx == 0 { return "\(Int(value)) \(units[idx])" }
    return String(format: "%.1f %@", value, units[idx])
}

func formatDuration(_ seconds: Double) -> String {
    if seconds <= 0 { return "-" }
    if seconds < 60 { return String(format: "%.0fs", seconds) }
    let m = Int(seconds) / 60
    let s = Int(seconds) % 60
    return String(format: "%dm%02ds", m, s)
}

struct StatusLED: View {
    let color: Color

    var body: some View {
        ZStack {
            Circle()
                .fill(color)
                .opacity(0.95)
                .frame(width: 10, height: 10)
            Circle()
                .fill(color)
                .opacity(0.16)
                .frame(width: 18, height: 18)
        }
    }
}

struct GlassCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.secondary)
                .tracking(0.8)
            content
        }
        .padding(12)
        .background(theme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.cardStroke, lineWidth: 1)
        )
    }

    private var theme: PopoverTheme {
        PopoverTheme(colorScheme: colorScheme)
    }
}

private struct ShutdownControl: View {
    @EnvironmentObject private var taskStore: TaskPresentationStore
    let theme: PopoverTheme

    var body: some View {
        Group {
            if let presentation = taskStore.shutdownPresentation, case .stopping = presentation {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 22, height: 22)
                    .background(theme.actionButtonBackground, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(theme.actionButtonStroke, lineWidth: 1)
                    )
                    .accessibilityLabel("Closing background service")
                    .help("Closing background service")
            } else {
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(theme.actionButtonBackground, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(theme.actionButtonStroke, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("Quit TelevyBackup")
            }
        }
    }
}

struct PopoverRootView: View {
    @Environment(\.appRuntime) private var model
    @EnvironmentObject var taskStore: TaskPresentationStore
    @EnvironmentObject var statusStore: StatusStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
                .disabled(taskStore.shutdownPresentation != nil)
            if let shutdownPresentation = taskStore.shutdownPresentation {
                shutdownNotice(shutdownPresentation)
            }
            OverviewView()
                .disabled(taskStore.shutdownPresentation != nil)
        }
        .padding(16)
        .frame(width: PopoverAutoSize.width, alignment: .topLeading)
        .background {
            // Background is applied via `.background` so it never participates in sizeThatFits
            // (unlike being a sibling in a ZStack), keeping popover height truly content-driven.
            ZStack {
                VisualEffectView(material: .popover, blendingMode: .behindWindow, state: .active)

                // Liquid-glass shell (one shape, no nested rounding)
                ContainerRelativeShape()
                    .fill(glassFill)
                ContainerRelativeShape()
                    .fill(glassHighlight)
                    .blendMode(.screen)
                ContainerRelativeShape()
                    .strokeBorder(glassStroke, lineWidth: 1)
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .bottom) {
            if let toast = taskStore.toastText {
                ToastPill(text: toast, isError: taskStore.toastIsError)
                    .padding(12)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }

    private var header: some View {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let snap = statusStore.snapshot
        let ageMs = snap == nil ? Int64.max : max(0, nowMs - (snap?.generatedAt ?? 0))
        let isDaemon = (snap?.source.kind == "daemon")
        let statusText: String = {
            if snap == nil { return "Status • Disconnected" }
            if !isDaemon { return "Status • Stale" }
            if ageMs > StatusFreshness.disconnectedMs { return "Status • Disconnected" }
            if ageMs > StatusFreshness.staleMs { return "Status • Stale" }
            return "Status • Live"
        }()
        let statusColor: Color = {
            if snap == nil { return .red }
            if !isDaemon { return .orange }
            if ageMs > StatusFreshness.disconnectedMs { return .red }
            if ageMs > StatusFreshness.staleMs { return .orange }
            return .green
        }()
        let backupButtonState = model.backupButtonState()

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                TelevyBackupBrandMark(size: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text("TelevyBackup")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.primary.opacity(0.95))
                    Text(statusText)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.secondary.opacity(0.95))
                }

                Spacer()

                Button {
                    model.triggerBackupPrimaryAction()
                } label: {
                    Group {
                        switch backupButtonState {
                        case .starting:
                            ProgressView()
                                .controlSize(.small)
                        case .idle:
                            Image(systemName: "play.fill")
                        case .stop:
                            Image(systemName: "stop.fill")
                        case .stopping:
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .font(.system(size: 11, weight: .heavy))
                        .frame(width: 22, height: 22)
                        .background(theme.actionButtonBackground, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(theme.actionButtonStroke, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(backupButtonState.isDisabled)
                .accessibilityLabel(backupButtonState.accessibilityLabel)
                .help(backupButtonState.accessibilityLabel)

                StatusLED(color: statusColor)

                Button {
                    model.openMainWindow()
                } label: {
                    Image(systemName: "rectangle.grid.2x2.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(theme.actionButtonBackground, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(theme.actionButtonStroke, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("Open main window")

                ShutdownControl(theme: theme)
            }
            .padding(.bottom, 12)

            Rectangle()
                .fill(theme.divider)
                .frame(height: 1)
        }
        .padding(.bottom, 2)
    }

    private func shutdownNotice(_ state: AppModel.ShutdownPresentation) -> some View {
        HStack(alignment: .top, spacing: 8) {
            switch state {
            case .stopping:
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Closing background service")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Finishing background work. Up to 10 seconds.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            case let .failed(message):
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Background service is still running")
                        .font(.system(size: 12, weight: .semibold))
                    Text(message)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Button("Keep Open") {
                    taskStore.shutdownPresentation = nil
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11, weight: .semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.divider)
                .frame(height: 1)
        }
    }

    private var glassFill: LinearGradient {
        LinearGradient(
            colors: theme.glassFill,
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var glassStroke: LinearGradient {
        LinearGradient(
            colors: theme.glassStroke,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var glassHighlight: LinearGradient {
        LinearGradient(
            colors: theme.glassHighlight,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var theme: PopoverTheme {
        PopoverTheme(colorScheme: colorScheme)
    }
}

struct OverviewView: View {
    @Environment(\.appRuntime) private var model
    @EnvironmentObject var statusStore: StatusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var measuredTargetsContentHeight: CGFloat = 0

    var body: some View {
        let snap = statusStore.snapshot
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let targetIds = snap?.targets.map(\.id) ?? []

        VStack(alignment: .leading, spacing: 14) {
            networkSection(snap: snap, nowMs: nowMs)
            targetsSection(snap: snap, nowMs: nowMs)
        }
        .onAppear {
#if !TELEVYBACKUP_TESTING
            if ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_DEMO"] != "1" {
                model.recoverRuntimeFromPopover()
            }
#endif
            measuredTargetsContentHeight = 0
            model.requestPopoverResize()
        }
        .onChange(of: targetIds) { _, _ in
            // Prevent a one-frame stale height when the target set changes.
            measuredTargetsContentHeight = 0
            model.requestPopoverResize()
        }
        .onChange(of: measuredTargetsContentHeight) { _, _ in
            model.requestPopoverResize()
        }
    }

    private func networkSection(snap: StatusSnapshot?, nowMs: Int64) -> some View {
        let staleAgeMs = snap == nil ? Int64.max : max(0, nowMs - (snap?.generatedAt ?? 0))
        let isDaemon = (snap?.source.kind == "daemon")
        let disconnected = isDaemon && staleAgeMs > StatusFreshness.disconnectedMs
        let hideValues = disconnected || (!isDaemon) || staleAgeMs > StatusFreshness.staleMs

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("NETWORK")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.secondary)
                    .tracking(0.8)
                Spacer()
                Text(updatedText(snap: snap, nowMs: nowMs))
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Color.secondary.opacity(0.92))
            }

            HStack(spacing: 12) {
                statChip(
                    title: "↑ Up",
                    titleColor: Color.blue.opacity(0.92),
                    value: formatRateChip(snap?.global.up.bytesPerSecond, hide: hideValues),
                    session: formatSessionChip(snap?.global.upTotal.bytes, hide: hideValues)
                )
                statChip(
                    title: "↓ Down",
                    titleColor: Color.secondary.opacity(0.88),
                    value: formatRateChip(snap?.global.down.bytesPerSecond, hide: hideValues),
                    session: formatSessionChip(snap?.global.downTotal.bytes, hide: hideValues)
                )
            }
        }
    }

    private func statChip(title: String, titleColor: Color, value: String, session: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(titleColor)
            Text(value)
                .font(.system(size: 14, weight: .heavy, design: .monospaced))
                .foregroundStyle(Color.primary.opacity(0.92))
            Text(session)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(Color.secondary.opacity(0.88))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.statChipBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.statChipStroke, lineWidth: 1)
        )
    }

    private func targetsSection(snap: StatusSnapshot?, nowMs: Int64) -> some View {
        let targets = snap?.targets ?? []

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("TARGETS")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.secondary)
                    .tracking(0.8)
                Spacer()
                Text("\(targets.count) targets")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Color.secondary.opacity(0.92))
            }

            targetsContainer(snap: snap, targets: targets)
        }
    }

    private func updatedText(snap: StatusSnapshot?, nowMs: Int64) -> String {
        guard let snap else { return "updated —" }
        let ageMs = max(0, nowMs - snap.generatedAt)
        if ageMs < 1_000 { return "updated \(ageMs)ms" }
        if ageMs < 60_000 { return "updated \(ageMs / 1000)s" }
        if ageMs < 3_600_000 { return "updated \(ageMs / 60_000)m" }
        return "updated \(ageMs / 3_600_000)h"
    }

    private func targetsContainer(snap: StatusSnapshot?, targets: [StatusTarget]) -> some View {
        let container = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let rowsHeight = measuredTargetsContentHeight > 1
            ? measuredTargetsContentHeight
            : model.estimatedTargetsRowsHeight(targetCount: targets.count)
        let shouldScroll = model.shouldScrollTargetsList(contentRowsHeight: rowsHeight)
        let listInsets = model.targetsListInsets(scrollEnabled: shouldScroll)
        let listMaxHeight = model.targetsListMaxHeight()

        return ZStack(alignment: .topLeading) {
            if targets.isEmpty {
                if snap == nil {
                    waitingForStatusEmptyState()
                } else {
                    targetsEmptyState()
                }
            } else if let snap {
                TargetsListView(
                    targets: targets,
                    snapshotGeneratedAtMs: snap.generatedAt,
                    snapshotSourceKind: snap.source.kind,
                    scrollEnabled: shouldScroll,
                    onMetricsChange: { contentHeight in
                        measuredTargetsContentHeight = contentHeight
                    }
                )
                .padding(listInsets)
            } else {
                waitingForStatusEmptyState()
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            LinearGradient(
                colors: theme.targetsContainerGradient,
                startPoint: .top,
                endPoint: .bottom
            )
            .clipShape(container)
        }
        .overlay(container.strokeBorder(theme.targetsContainerStroke, lineWidth: 1))
        .clipShape(container)
        .popoverTargetsContainerHeight(
            empty: targets.isEmpty,
            scroll: !targets.isEmpty && shouldScroll,
            emptyHeight: model.targetsEmptyStateHeight(),
            scrollHeight: listMaxHeight
        )
    }

    private func targetsEmptyState() -> some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(theme.emptyStateTileBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(theme.emptyStateTileStroke, lineWidth: 1)
                    )
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(theme.emptyStateSymbol)
            }
            .frame(width: 80, height: 80)
            .padding(.bottom, 2)

            Text("No targets yet")
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(Color.primary.opacity(0.92))
            Text("Add a folder to back up in Settings.")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.92))

            Button("Open Settings…") { model.openSettingsWindow() }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.large)
                .frame(width: 152)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func waitingForStatusEmptyState() -> some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(theme.emptyStateTileBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(theme.emptyStateTileStroke, lineWidth: 1)
                    )
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(theme.emptyStateSymbol)
            }
            .frame(width: 80, height: 80)
            .padding(.bottom, 2)

            Text("Waiting for status…")
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(Color.primary.opacity(0.92))
            Text("Starting daemon and reading snapshots.")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.92))

            Button("Open Settings…") { model.openSettingsWindow() }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .frame(width: 152)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func formatSessionChip(_ bytes: Int64?, hide: Bool) -> String {
        if hide { return "Session —" }
        guard let bytes else { return "Session —" }
        return "Session \(formatBytes(bytes))"
    }

    private func formatRateChip(_ bps: Int64?, hide: Bool) -> String {
        if hide { return "—" }
        guard let bps else { return "—" }
        return "\(formatBytes(bps))/s"
    }

    private var theme: PopoverTheme {
        PopoverTheme(colorScheme: colorScheme)
    }
}

private extension View {
    @ViewBuilder
    func popoverTargetsContainerHeight(
        empty: Bool,
        scroll: Bool,
        emptyHeight: CGFloat,
        scrollHeight: CGFloat
    ) -> some View {
        if empty {
            self.frame(height: emptyHeight)
        } else if scroll {
            self.frame(height: scrollHeight, alignment: .top)
        } else {
            self
        }
    }
}

private struct TargetsListView: View {
    @Environment(\.appRuntime) private var model
    @EnvironmentObject var taskStore: TaskPresentationStore
    @Environment(\.colorScheme) private var colorScheme
    let targets: [StatusTarget]
    let snapshotGeneratedAtMs: Int64
    let snapshotSourceKind: String
    let scrollEnabled: Bool
    var onMetricsChange: ((CGFloat) -> Void)? = nil

    @State private var contentMinY: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var containerHeight: CGFloat = 0

    private struct ContentMetrics: Equatable {
        let minY: CGFloat
        let height: CGFloat
    }

    private struct ContentMetricsKey: PreferenceKey {
        static var defaultValue: ContentMetrics = .init(minY: 0, height: 0)
        static func reduce(value: inout ContentMetrics, nextValue: () -> ContentMetrics) {
            value = nextValue()
        }
    }

    private struct ContainerHeightKey: PreferenceKey {
        static var defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = nextValue()
        }
    }

    var body: some View {
        Group {
            if scrollEnabled {
                ScrollView(.vertical) {
                    listRows
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: ContentMetricsKey.self,
                                    value: ContentMetrics(
                                        minY: proxy.frame(in: .named("targetsScroll")).minY,
                                        height: proxy.size.height
                                    )
                                )
                            }
                        )
                }
                .coordinateSpace(name: "targetsScroll")
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: ContainerHeightKey.self, value: proxy.size.height)
                    }
                )
                .mask(fadeMask)
            } else {
                listRows
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: ContentMetricsKey.self,
                                value: ContentMetrics(minY: 0, height: proxy.size.height)
                            )
                        }
                    )
            }
        }
        .onPreferenceChange(ContentMetricsKey.self) { v in
            contentMinY = v.minY
            contentHeight = v.height
            onMetricsChange?(v.height)
        }
        .onPreferenceChange(ContainerHeightKey.self) { h in
            containerHeight = h
        }
    }

    private var listRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(targets.enumerated()), id: \.element.id) { idx, t in
                TargetRowView(target: t, snapshotGeneratedAtMs: snapshotGeneratedAtMs, snapshotSourceKind: snapshotSourceKind)
                if idx != targets.count - 1 {
                    Rectangle()
                        .fill(theme.divider)
                        .frame(height: 1)
                        .padding(.horizontal, 12)
                }
            }
        }
    }

    private var fadeMask: some View {
        let fade: CGFloat = 16
        let canScroll = contentHeight > containerHeight + 1
        let atTop = contentMinY >= -0.5
        let bottomEdge = contentMinY + contentHeight
        let atBottom = bottomEdge <= containerHeight + 0.5
        let showTop = canScroll && !atTop
        let showBottom = canScroll && !atBottom

        return VStack(spacing: 0) {
            LinearGradient(
                colors: [Color.black.opacity(showTop ? 0 : 1), Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: fade)
            Rectangle().fill(Color.black).frame(maxHeight: .infinity)
            LinearGradient(
                colors: [Color.black, Color.black.opacity(showBottom ? 0 : 1)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: fade)
        }
    }

    private var theme: PopoverTheme {
        PopoverTheme(colorScheme: colorScheme)
    }
}

private struct TargetRowView: View {
    @Environment(\.appRuntime) private var model
    @EnvironmentObject var taskStore: TaskPresentationStore
    @Environment(\.colorScheme) private var colorScheme
    let target: StatusTarget
    let snapshotGeneratedAtMs: Int64
    let snapshotSourceKind: String

    var body: some View {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let staleAgeMs = max(0, nowMs - snapshotGeneratedAtMs)
        let isDaemon = (snapshotSourceKind == "daemon")
        let disconnected = isDaemon && staleAgeMs > StatusFreshness.disconnectedMs

        let cliRunning = (taskStore.activeTask?.state == "running") && (taskStore.activeTask?.targetId == target.targetId)
        let daemonRunning =
            (target.state == "running") && !disconnected && (isDaemon && staleAgeMs <= StatusFreshness.disconnectedMs)
        let running = cliRunning || daemonRunning

        return Button {
            model.openMainWindow(destination: model.mainWindowDestination(for: target))
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                if running {
                    runningRow(nowMs: nowMs, staleAgeMs: staleAgeMs, isDaemon: isDaemon, disconnected: disconnected)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.runningRowBackground)
                } else {
                    idleRow(nowMs: nowMs, staleAgeMs: staleAgeMs, isDaemon: isDaemon, disconnected: disconnected)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel("Open \(displayLabel()) in main window")
        .accessibilityHint("Open target details")
    }

    private func displayLabel() -> String {
        if let label = target.label, !label.isEmpty { return label }
        return shortId(target.targetId)
    }

    private func shortId(_ id: String) -> String {
        if id.count <= 8 { return id }
        return String(id.suffix(8))
    }

    private func stateBadge(staleAgeMs: Int64, isDaemon: Bool) -> some View {
        let (text, c): (String, Color) = {
            if taskStore.backupRequest?.includes(targetId: target.targetId) == true {
                return ("Starting", .blue)
            }
            if (taskStore.activeTask?.state == "running") && (taskStore.activeTask?.targetId == target.targetId) {
                return ("Running", .blue)
            }
            if !isDaemon || staleAgeMs > StatusFreshness.staleMs { return ("Stale", .orange) }
            if target.state == "running" { return ("Running", .blue) }
            if target.backupQueue?.activeBatchId != nil || target.backupQueue?.pendingBatchId != nil {
                return ("Queued", TargetUserStatus.queued.tint)
            }
            if target.state == "failed" || target.lastRun?.status == "failed" { return ("Failed", .red) }
            if target.state == "stale" { return ("Stale", .orange) }
            return ("Idle", .secondary)
        }()

        return HStack(spacing: 6) {
            Circle()
                .fill(c)
                .frame(width: 6, height: 6)
                .opacity(0.90)
            Text(text)
                .font(.system(size: 11.5, weight: .heavy))
                .foregroundStyle(c.opacity(0.95))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(theme.badgeBackground, in: RoundedRectangle(cornerRadius: 9.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .strokeBorder(theme.badgeStroke, lineWidth: 1)
        )
    }

    private func formatRateInline(_ bps: Int64?) -> String {
        guard let bps else { return "—" }
        return "\(formatBytes(bps))/s"
    }

    private func runningRow(nowMs: Int64, staleAgeMs: Int64, isDaemon: Bool, disconnected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(displayLabel())
                    .font(.system(size: 13.5, weight: .heavy))
                    .foregroundStyle(Color.primary.opacity(0.92))
                stateBadge(staleAgeMs: staleAgeMs, isDaemon: isDaemon)
                Spacer()
                Text("↑ \(formatRateInline(target.up.bytesPerSecond))")
                    .font(.system(size: 12, weight: .heavy, design: .monospaced))
                    .foregroundStyle(Color.primary.opacity(0.92))
            }

            Text(runningSummary(nowMs: nowMs))
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.secondary.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)

            runningActivity
            if TargetPresentation.hasNextQueuedBackup(target: target) {
                Text("Next queued")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(TargetUserStatus.queued.tint.opacity(0.92))
            }
        }
    }

    private func idleRow(nowMs: Int64, staleAgeMs: Int64, isDaemon: Bool, disconnected: Bool) -> some View {
        let failed = target.state == "failed" || target.lastRun?.status == "failed"
        let showStale = (!isDaemon) || staleAgeMs > StatusFreshness.staleMs

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(displayLabel())
                    .font(.system(size: 13.5, weight: .heavy))
                    .foregroundStyle(Color.primary.opacity(0.92))
                stateBadge(staleAgeMs: staleAgeMs, isDaemon: isDaemon)
                Spacer()
                Text(rightTopText(nowMs: nowMs, staleAgeMs: staleAgeMs, isDaemon: isDaemon, disconnected: disconnected))
                    .font(.system(size: 12, weight: failed ? .heavy : .semibold, design: failed ? .monospaced : .default))
                    .foregroundStyle(failed ? Color.primary.opacity(0.92) : Color.secondary.opacity(0.92))
            }

            HStack(alignment: .firstTextBaseline) {
                Text(target.sourcePath)
                    .font(.system(size: 10.8, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(0.95))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(rightBottomText(nowMs: nowMs, staleAgeMs: staleAgeMs, isDaemon: isDaemon, showStale: showStale, failed: failed))
                    .font(rightBottomFont(showStale: showStale, failed: failed))
                    .foregroundStyle(Color.secondary.opacity(0.92))
            }
        }
    }

    private func rightBottomFont(showStale: Bool, failed: Bool) -> Font {
        if failed {
            return .system(size: 12, weight: .semibold)
        }
        if showStale {
            return .system(size: 11.5, weight: .heavy, design: .monospaced)
        }
        return .system(size: 11.5, weight: .heavy, design: .monospaced)
    }

    @ViewBuilder
    private var runningActivity: some View {
        let phase = effectiveProgress()?.phase
        if TargetPresentation.isConnectingPhase(phase) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Connecting")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(0.92))
            }
        } else {
            BackupUnifiedProgressBar(
                visual: TargetPresentation.backupProgressVisual(effectiveProgress()),
                tint: .blue
            )
        }
    }

    private func rightTopText(nowMs: Int64, staleAgeMs: Int64, isDaemon: Bool, disconnected: Bool) -> String {
        if disconnected { return "—" }
        if taskStore.backupRequest?.includes(targetId: target.targetId) == true { return "Starting" }
        if target.backupQueue?.activeBatchId != nil || target.backupQueue?.pendingBatchId != nil {
            return "Queued"
        }
        if target.state == "failed" || target.lastRun?.status == "failed" {
            return target.lastRun?.errorCode ?? "failed"
        }
        if !isDaemon || staleAgeMs > StatusFreshness.staleMs {
            return "updated \(formatUpdatedAge(staleAgeMs)) ago"
        }
        if let finishedAt = target.lastRun?.finishedAt, let date = parseIso(finishedAt) {
            let age = Int(nowMs / 1000) - Int(date.timeIntervalSince1970)
            return "Last \(formatRelativeSeconds(age))"
        }
        return "Last —"
    }

    private func rightBottomText(nowMs: Int64, staleAgeMs: Int64, isDaemon: Bool, showStale: Bool, failed: Bool) -> String {
        if taskStore.backupRequest?.includes(targetId: target.targetId) == true {
            return "Contacting daemon"
        }
        if target.backupQueue?.activeBatchId != nil || target.backupQueue?.pendingBatchId != nil {
            return "Waiting for serial backup"
        }
        if failed {
            if let finishedAt = target.lastRun?.finishedAt, let date = parseIso(finishedAt) {
                let age = Int(nowMs / 1000) - Int(date.timeIntervalSince1970)
                return "Last \(formatRelativeSeconds(age))"
            }
            return "Last —"
        }
        if showStale { return "—" }

        let dur = target.lastRun?.durationSeconds ?? 0
        if let bytes = target.lastRun?.bytesUploaded, bytes > 0, dur > 0 {
            return "+\(formatBytes(bytes)) • \(formatElapsed(seconds: Int(dur)))"
        }

        let mutParts: [String] = {
            var parts: [String] = []
            if let files = target.lastRun?.filesIndexed, files > 0 {
                parts.append("\(files) files")
            }
            if let deduped = target.lastRun?.bytesDeduped, deduped > 0 {
                parts.append("saved \(formatBytes(deduped))")
            }
            if dur > 0 {
                parts.append(formatElapsed(seconds: Int(dur)))
            }
            return parts
        }()
        if !mutParts.isEmpty {
            return mutParts.joined(separator: " • ")
        }

        return "—"
    }

    private func runningSummary(nowMs: Int64) -> String {
        let p = effectiveProgress()

        if let t = taskStore.activeTask,
           t.state == "running",
           t.targetId == target.targetId
        {
            let phase = TargetPresentation.stageText(p?.phase ?? t.progress?.phase) ?? "Working"
            let elapsed = elapsedText(nowMs: nowMs)
            // Help the Swift type-checker by splitting nil-coalescing chains.
            let bytesUploadedLocal = p?.bytesUploaded ?? p?.bytesUploadedSource
            let bytesUploadedTask = t.progress?.bytesUploaded ?? t.progress?.bytesUploadedSource
            let bytesUploaded = bytesUploadedLocal ?? bytesUploadedTask ?? 0
            let bytesRead = p?.bytesRead ?? t.progress?.bytesRead ?? 0
            let metric: String
            switch t.kind {
            case "backup":
                if bytesUploaded > 0 {
                    metric = "Uploaded \(formatBytes(bytesUploaded))"
                } else if bytesRead > 0 {
                    metric = "Read \(formatBytes(bytesRead))"
                } else if let files = p?.filesDone ?? t.progress?.filesDone, files > 0 {
                    metric = "Indexed \(files) files"
                } else if let chunks = p?.chunksDone ?? t.progress?.chunksDone, chunks > 0 {
                    metric = "Scanned \(chunks) chunks"
                } else {
                    metric = "Running"
                }
            case "restore":
                metric = "Written \(formatBytes(bytesRead))"
            case "verify":
                metric = "Checked \(formatBytes(bytesRead))"
            default:
                metric = "Progress \(formatBytes(bytesRead))"
            }
            return "\(t.kind.capitalized) \(phase) • \(metric) • Elapsed \(elapsed)"
        }

        let elapsed = elapsedText(nowMs: nowMs)
        let phase = TargetPresentation.stageText(p?.phase) ?? "Working"
        let bytesUploaded = p?.bytesUploaded ?? p?.bytesUploadedSource ?? 0
        let bytesRead = p?.bytesRead ?? 0
        let metric: String
        if bytesUploaded > 0 {
            metric = "Uploaded \(formatBytes(bytesUploaded))"
        } else if bytesRead > 0 {
            metric = "Read \(formatBytes(bytesRead))"
        } else if let files = p?.filesDone, files > 0 {
            metric = "Indexed \(files) files"
        } else if let chunks = p?.chunksDone, chunks > 0 {
            metric = "Scanned \(chunks) chunks"
        } else {
            metric = "Running"
        }
        return "Backup \(phase) • \(metric) • Elapsed \(elapsed)"
    }

    private func effectiveProgress() -> StatusProgress? {
        if let t = taskStore.activeTask,
           t.state == "running",
           t.targetId == target.targetId
        {
            return t.progress ?? target.progress
        }
        if let daemonProgress = target.progress {
            return daemonProgress
        }
        return nil
    }

    private func elapsedText(nowMs: Int64) -> String {
        if let t = taskStore.activeTask,
           t.state == "running",
           t.targetId == target.targetId
        {
            let seconds = Int(Date().timeIntervalSince(t.startedAt))
            return formatElapsed(seconds: max(0, seconds))
        }
        guard let since = target.runningSince else { return "—" }
        let seconds = max(0, (nowMs - since)) / 1000
        return formatElapsed(seconds: Int(seconds))
    }

    private func lastRunText(nowMs: Int64) -> String {
        guard let finishedAt = target.lastRun?.finishedAt,
              let date = parseIso(finishedAt)
        else { return "Last run: —" }
        let age = Int(nowMs / 1000) - Int(date.timeIntervalSince1970)
        let rel = formatRelativeSeconds(age)
        let dur = target.lastRun?.durationSeconds ?? 0
        let durText = dur > 0 ? formatElapsed(seconds: Int(dur)) : "—"
        return "Last run: \(rel) • \(durText)"
    }

    private func parseIso(_ s: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: s) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: s)
    }

    private func formatRelativeSeconds(_ s: Int) -> String {
        if s < 5 { return "just now" }
        if s < 60 { return "\(s)s ago" }
        if s < 3600 { return "\(s / 60)m ago" }
        if s < 86400 { return "\(s / 3600)h ago" }
        return "\(s / 86400)d ago"
    }

    private func formatElapsed(seconds: Int) -> String {
        if seconds < 60 { return String(format: "00:%02d", seconds) }
        if seconds < 3600 {
            let m = seconds / 60
            let s = seconds % 60
            return String(format: "%02d:%02d", m, s)
        }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        return String(format: "%02d:%02d", h, m)
    }

    private func formatUpdatedAge(_ ms: Int64) -> String {
        if ms < 1_000 { return "\(ms)ms" }
        if ms < 60_000 { return "\(ms / 1000)s" }
        if ms < 3_600_000 { return "\(ms / 60_000)m" }
        return "\(ms / 3_600_000)h"
    }

    private var theme: PopoverTheme {
        PopoverTheme(colorScheme: colorScheme)
    }

}

struct SettingsView: View {
    @Environment(\.appRuntime) private var model
    @EnvironmentObject var settingsStore: SettingsStore
    @EnvironmentObject var taskStore: TaskPresentationStore
    @FocusState private var tokenFocused: Bool
    @FocusState private var apiHashFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GlassCard(title: "TELEGRAM") {
                    HStack {
                        Text("Secrets")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(settingsStore.secretPresenceFetchInFlight ? "Checking…" : (settingsStore.secretPresenceKnown ? "Checked" : "Not checked"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Button("Check") { model.refreshSecretsPresence(force: true) }
                            .buttonStyle(.bordered)
                            .disabled(settingsStore.secretPresenceFetchInFlight)
                    }
                    Divider().opacity(0.4)

                    HStack {
                        Text("Bot Token")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(settingsStore.secretPresenceKnown ? (settingsStore.botTokenPresent ? "Saved (encrypted)" : "Not set") : "Not checked")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(settingsStore.secretPresenceKnown && settingsStore.botTokenPresent ? Color.green : Color.secondary)
                    }
                    Divider().opacity(0.4)

                    HStack {
                        Text("Chat ID")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        TextField("-100123…", text: $settingsStore.chatId)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                    }

                    HStack {
                        SecureField("Paste new bot token", text: $settingsStore.botTokenDraft)
                            .focused($tokenFocused)
                        Button("Save token") { model.setBotToken() }
                            .buttonStyle(.bordered)
                    }

                    Divider().opacity(0.4)

                    HStack {
                        Text("API ID")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        TextField("123456", text: $settingsStore.mtprotoApiId)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                    }

                    HStack {
                        Text("API hash")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(settingsStore.secretPresenceKnown ? (settingsStore.mtprotoApiHashPresent ? "Saved (encrypted)" : "Not set") : "Not checked")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(settingsStore.secretPresenceKnown && settingsStore.mtprotoApiHashPresent ? Color.green : Color.secondary)
                    }

                    HStack(spacing: 8) {
                        SecureField("Paste api_hash", text: $settingsStore.mtprotoApiHashDraft)
                            .focused($apiHashFocused)
                        Button("Save api_hash") { model.setMtprotoApiHash() }
                            .buttonStyle(.bordered)
                    }

                    HStack {
                        Button("Clear session") { model.clearMtprotoSession() }
                            .buttonStyle(.bordered)
                        Spacer()
                        Text(settingsStore.secretPresenceKnown ? (settingsStore.mtprotoSessionPresent ? "Session: saved" : "Session: none") : "Session: not checked")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Button("Test connection") { model.testConnection() }
                            .buttonStyle(.bordered)
                        Spacer()
                    }

                    HStack {
                        Button("Migrate Keychain") { model.migrateKeychainSecrets() }
                            .buttonStyle(.bordered)
                        Button("Ensure master key") { model.initMasterKey() }
                            .buttonStyle(.bordered)
                        Spacer()
                        Text(settingsStore.secretPresenceKnown ? (settingsStore.masterKeyPresent ? "Master key: ready" : "Master key: missing") : "Master key: not checked")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(settingsStore.secretPresenceKnown ? (settingsStore.masterKeyPresent ? Color.secondary : Color.red) : Color.secondary)
                    }
                }

                GlassCard(title: "SCHEDULE") {
                    Toggle("Enable", isOn: $settingsStore.scheduleEnabled)
                    HStack {
                        Text("Frequency")
                        Spacer()
                        Picker("", selection: $settingsStore.scheduleKind) {
                            Text("Hourly").tag("hourly")
                            Text("Daily").tag("daily")
                        }
                        .pickerStyle(.menu)
                    }
                }

                HStack(spacing: 10) {
                    Button("Open logs") { model.openLogs() }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Save") { model.saveSettings() }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: tokenFocused) { _, isFocused in
            if isFocused, settingsStore.botTokenDraftIsMasked {
                settingsStore.botTokenDraft = ""
                settingsStore.botTokenDraftIsMasked = false
            }
        }
        .onChange(of: apiHashFocused) { _, isFocused in
            if isFocused, settingsStore.mtprotoApiHashDraftIsMasked {
                settingsStore.mtprotoApiHashDraft = ""
                settingsStore.mtprotoApiHashDraftIsMasked = false
            }
        }
    }

}

struct ToastPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    let isError: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isError ? Color.red : Color.green)
                .frame(width: 8, height: 8)
                .opacity(0.95)
            Text(text)
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(Color.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.toastStroke, lineWidth: 1))
        .shadow(color: theme.toastShadow, radius: 10, x: 0, y: 4)
    }

    private var theme: PopoverTheme {
        PopoverTheme(colorScheme: colorScheme)
    }
}

private enum SettingsTitlebarAccessory {
    static let identifier = NSUserInterfaceItemIdentifier("televybackup.settings.title")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let popover = NSPopover()
    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []
    private let menuBarFailureLatch = MenuBarFailureLatch()
    private var menuBarFailureExpiryWork: DispatchWorkItem?
    private var menuBarLastStatusIngressAt: Date?
    private var appliedMenuBarPresentation: MenuBarPresentation?
    private let menuBarStatusItemImageStore = MenuBarStatusItemImageStore()
    private var popoverHost: NSHostingController<AnyView>? = nil
    private var popoverResizeScheduled: Bool = false
    private var persistentWindowCoordinator: PersistentWindowActivationCoordinator?
    private let appearanceOverride = ModelStore.shared.appearanceOverride
    private var terminationInProgress = false
    private let lifecycleGate = GuiLifecycleGate()
    private var guiControlServer: GuiControlServer?
    private var guiOnlyExitRequested = false
    private var menuCompleteExitRequested = false

    // Prevent accidental multi-launch (e.g. `open -n`) from creating duplicate status bar items and
    // competing daemons. We keep the earliest-launched instance alive and exit the rest.
    private func exitIfSecondaryInstance() {
        // Allow multiple instances for automated UI snapshots/debug workflows if needed.
        if ProcessInfo.processInfo.environment["TELEVYBACKUP_ALLOW_MULTI_INSTANCE"] == "1" {
            return
        }
        if ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_SNAPSHOT_DIR"] != nil {
            return
        }

        guard let bundleId = Bundle.main.bundleIdentifier else { return }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        guard apps.count > 1 else { return }

        let mePid = getpid()
        let sorted = apps.sorted { a, b in
            if let ad = a.launchDate, let bd = b.launchDate, ad != bd {
                return ad < bd
            }
            return a.processIdentifier < b.processIdentifier
        }
        guard let primary = sorted.first else { return }
        if primary.processIdentifier == mePid { return }

        // Best-effort: focus the primary instance, then exit quickly.
        primary.activate(options: [.activateAllWindows])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            Darwin.exit(0)
        }
    }

    private func updateStatusItemImageIfNeeded(
        for activity: MenuBarActivityState,
        button: NSStatusBarButton
    ) {
        guard let image = menuBarStatusItemImageStore.imageIfNeeded(
            for: activity,
            isDev: isDevAppVariant(),
            appearance: button.effectiveAppearance
        ) else {
            return
        }
        button.image = image
    }

    private func statusItemName() -> String {
        isDevAppVariant() ? "TelevyBackup Dev" : "TelevyBackup"
    }

    private func localMenuBarTask() -> MenuBarLocalTask? {
        guard let task = ModelStore.shared.taskPresentationStore.activeTask else { return nil }
        return MenuBarLocalTask(id: task.id, kind: task.kind, state: task.state, targetId: task.targetId)
    }

    private func refreshMenuBarPresentation() {
        guard let button = statusItem?.button else { return }
        let status = ModelStore.shared.statusStore.state
        let presentation = MenuBarPresentation.make(
            snapshot: status.snapshot,
            connectionPhase: status.connectionPhase,
            localTask: localMenuBarTask(),
            hasLiveFailure: menuBarFailureLatch.isActive(),
            showsTransferRates: MenuBarPreferences.showsTransferRates()
        )
        updateStatusItemImageIfNeeded(for: presentation.activity, button: button)
        if appliedMenuBarPresentation?.activity != presentation.activity {
            button.toolTip = "\(statusItemName()): \(presentation.activity.accessibilityDescription)"
        }
        if appliedMenuBarPresentation?.title != presentation.title {
            button.attributedTitle = menuBarRateAttributedTitle(presentation.title)
        }
        appliedMenuBarPresentation = presentation
        scheduleMenuBarFailureExpiry()
    }

    private func menuBarRateAttributedTitle(_ title: String) -> NSAttributedString {
        NSAttributedString(
            string: title,
            attributes: title.isEmpty ? [:] : [
                .font: NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            ]
        )
    }

    private func scheduleMenuBarFailureExpiry() {
        menuBarFailureExpiryWork?.cancel()
        guard let expiry = menuBarFailureLatch.failureExpiresAt else { return }
        let delay = max(0, expiry.timeIntervalSinceNow)
        let work = DispatchWorkItem { [weak self] in
            self?.refreshMenuBarPresentation()
        }
        menuBarFailureExpiryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func resetMenuBarStatusSession() {
        menuBarLastStatusIngressAt = nil
        menuBarFailureLatch.resetStatusSession()
        refreshMenuBarPresentation()
    }

    private func observeMenuBarStatusIngress(_ snapshot: StatusSnapshot) {
        let now = Date()
        if MenuBarFailureLatch.requiresStatusSessionReset(
            previousIngressAt: menuBarLastStatusIngressAt,
            now: now,
            maximumGap: TimeInterval(StatusFreshness.staleMs) / 1_000
        ) {
            menuBarFailureLatch.resetStatusSession()
        }
        menuBarLastStatusIngressAt = now
        menuBarFailureLatch.observeStatus(snapshot: snapshot, connectionPhase: .fresh, now: now)
        refreshMenuBarPresentation()
    }

    private func bindMenuBarPresentation() {
        ModelStore.shared.onStatusStreamEnded = { [weak self] in
            self?.resetMenuBarStatusSession()
        }
        ModelStore.shared.statusStore.onIngress = { [weak self] snapshot in
            let observe: () -> Void = {
                self?.observeMenuBarStatusIngress(snapshot)
            }
            if Thread.isMainThread {
                observe()
            } else {
                DispatchQueue.main.async(execute: observe)
            }
        }

        ModelStore.shared.statusStore.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshMenuBarPresentation()
            }
            .store(in: &cancellables)

        ModelStore.shared.taskPresentationStore.$activeTask
            .receive(on: DispatchQueue.main)
            .sink { [weak self] task in
                let local = task.map {
                    MenuBarLocalTask(id: $0.id, kind: $0.kind, state: $0.state, targetId: $0.targetId)
                }
                self?.menuBarFailureLatch.observeLocalTask(local)
                self?.refreshMenuBarPresentation()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: UserDefaults.standard)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMenuBarPresentation() }
            .store(in: &cancellables)

        statusItem?.button?.publisher(for: \.effectiveAppearance)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshMenuBarPresentation()
            }
            .store(in: &cancellables)
    }

#if TELEVYBACKUP_GUI_LIFECYCLE_TESTING
    private func writeBrowseMountHILResult(_ value: String, path: String) {
        let resultURL = URL(fileURLWithPath: path)
        var contents = (try? String(contentsOf: resultURL, encoding: .utf8)) ?? ""
        contents.append(value)
        contents.append("\n")
        try? Data(contents.utf8).write(
            to: resultURL,
            options: .atomic
        )
    }

    private func scheduleBrowseMountHILIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        guard let targetId = environment["TELEVYBACKUP_BROWSE_HIL_TARGET_ID"],
              !targetId.isEmpty,
              let resultPath = environment["TELEVYBACKUP_BROWSE_HIL_RESULT"],
              !resultPath.isEmpty
        else {
            return
        }
        let repeatCount = min(
            max(Int(environment["TELEVYBACKUP_BROWSE_HIL_REPEAT"] ?? "1") ?? 1, 1),
            4
        )
        let allowCachedCatalog = environment["TELEVYBACKUP_BROWSE_HIL_ALLOW_CACHED"] != "0"

        func attempt(_ number: Int, repeatIndex: Int = 1) {
            guard number < 120 else {
                writeBrowseMountHILResult("error:daemon_not_ready", path: resultPath)
                return
            }
            guard ModelStore.shared.ensureDaemonRunning() else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    attempt(number + 1, repeatIndex: repeatIndex)
                }
                return
            }
            ModelStore.shared.browseTargetInFinder(
                targetId: targetId,
                allowCachedCatalog: allowCachedCatalog
            ) { [weak self] result in
                guard let self else { return }
                let outcome: String
                switch result {
                case .success:
                    outcome = "ok:mounted"
                    if repeatIndex == repeatCount,
                       environment["TELEVYBACKUP_BROWSE_HIL_AUTO_UNMOUNT"] == "1"
                    {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            ModelStore.shared.unmountTargetInFinder(targetId: targetId) { unmount in
                                switch unmount {
                                case .success:
                                    self.writeBrowseMountHILResult("ok:unmounted", path: resultPath)
                                case let .failure(error):
                                    self.writeBrowseMountHILResult(
                                        "error:unmount_\(error.code)",
                                        path: resultPath
                                    )
                                }
                            }
                        }
                    }
                case let .failure(error):
                    outcome = "error:\(error.code)"
                }
                self.writeBrowseMountHILResult(outcome, path: resultPath)
                if repeatIndex < repeatCount {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        attempt(0, repeatIndex: repeatIndex + 1)
                    }
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            attempt(0)
        }
    }
#endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        exitIfSecondaryInstance()
        appearanceOverride.apply(to: NSApp)
        ModelStore.shared.closePopoverForTargetNavigation = { [weak self] in
            self?.closePopover(nil)
        }

        let coordinator = PersistentWindowActivationCoordinator(
            application: NSApp,
            closePopover: { [weak self] in self?.closePopover(nil) },
            reportFailure: { message in
                ModelStore.shared.reportWindowActivationPolicyFailure(message)
            }
        )
        persistentWindowCoordinator = coordinator
        ModelStore.shared.persistentWindowPresentationHandler = { [weak self] window, id in
            guard let self, let coordinator = self.persistentWindowCoordinator else {
                NSApp.activate(ignoringOtherApps: true)
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
                return
            }
            coordinator.present(window, id: id)
        }

        if !guiControlRegistrationIsDisabled() {
            let server = GuiControlServer(
                dataDir: ModelStore.shared.guiControlDataDirURL(),
                bundleId: Bundle.main.bundleIdentifier ?? "unknown",
                requestQuit: { [weak self] in
                    self?.requestGuiOnlyExitFromControlPlane()
                        ?? .unavailable("GUI controller is no longer available")
                }
            )
            if let failure = server.start() {
                fputs("TelevyBackup GUI control unavailable: \(failure)\n", stderr)
                Darwin.exit(1)
            }
            guiControlServer = server
        }

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = status
        if let button = status.button {
            updateStatusItemImageIfNeeded(for: .idle, button: button)
            button.action = #selector(handleStatusItemClick(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        bindMenuBarPresentation()
        refreshMenuBarPresentation()
        ModelStore.shared.menuQuickActionFailureHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.showPopover(nil)
            }
        }

        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: PopoverAutoSize.width, height: 460)
        appearanceOverride.apply(to: popover)
        let content: AnyView = ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_DEMO_SCENE"] == "menu-quick-actions"
            ? AnyView(MenuQuickActionsPreview())
            : AnyView(PopoverRootView())
        let host = NSHostingController(
            rootView: AnyView(
                content
                    .environment(\.appRuntime, ModelStore.shared)
                    .environmentObject(ModelStore.shared.statusStore)
                    .environmentObject(ModelStore.shared.taskPresentationStore)
                    .appAppearanceOverride(appearanceOverride)
            )
        )
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = NSColor.clear.cgColor
        popover.contentViewController = host
        popoverHost = host

        // Best-effort: keep daemon running even if the popover is not opened yet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
            // UI demo (used for scripted screenshots) should not depend on daemon/keychain.
            if ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_DEMO"] == "1" {
                return
            }

            // Snapshot Access registration may involve launchd/SMAppService and can take several
            // seconds or fail when the operator has not granted privacy access. Start the daemon
            // and its status stream first so the GUI remains connected while that independent
            // migration is settling. Registration may stop a stale daemon during migration, so
            // repeat the recovery sequence after the callback as well.
            ModelStore.shared.ensureDaemonRunning()
            ModelStore.shared.recoverSnapshotBrowseSessionsIfNeeded()
            ModelStore.shared.ensureStatusStreamRunning()
            ModelStore.shared.ensureSnapshotAccessRegistration { success, error in
                if !success {
                    if let error {
                        ModelStore.shared.reportSnapshotAccessRegistrationFailure(error)
                    }
                }
                ModelStore.shared.refreshRuntimeAfterSnapshotAccessRegistration()
            }
        }

        ModelStore.shared.taskPresentationStore.$popoverResizeToken
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.schedulePopoverResize()
            }
            .store(in: &cancellables)

        schedulePopoverResize()

        if ProcessInfo.processInfo.environment["TELEVYBACKUP_SHOW_POPOVER_ON_LAUNCH"] != "0" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.showPopover(nil)
            }
        }

        #if TELEVYBACKUP_GUI_LIFECYCLE_TESTING
        scheduleCompleteExitForLifecycleTestIfRequested()
        scheduleBrowseMountHILIfRequested()
        #endif

        let env = ProcessInfo.processInfo.environment
        let shouldOpenSettings = env["TELEVYBACKUP_OPEN_SETTINGS_ON_LAUNCH"] == "1"
            || ModelStore.shared.openSettingsOnLaunchOverrideEnabled()
        let shouldOpenMainWindow = env["TELEVYBACKUP_OPEN_MAIN_WINDOW_ON_LAUNCH"] == "1"
            || ModelStore.shared.openMainWindowOnLaunchOverrideEnabled()

        if shouldOpenMainWindow {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                NSApp.activate(ignoringOtherApps: true)
                ModelStore.shared.openMainWindow()
            }
        }

        if shouldOpenSettings {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                NSApp.activate(ignoringOtherApps: true)
                ModelStore.shared.openSettingsWindow()
            }
        }

        // Fallback: if the status item/popover isn't visible (common when launching from Terminal or
        // when the menu bar is hidden), open Settings so the user has a visible UI entrypoint.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.70) {
            if shouldOpenSettings || shouldOpenMainWindow {
                return
            }
            if self.statusItem?.button == nil {
                NSApp.activate(ignoringOtherApps: true)
                ModelStore.shared.openSettingsWindow()
                return
            }
            if ProcessInfo.processInfo.environment["TELEVYBACKUP_SHOW_POPOVER_ON_LAUNCH"] != "0",
               !self.popover.isShown
            {
                self.showPopover(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if !self.popover.isShown {
                        NSApp.activate(ignoringOtherApps: true)
                        ModelStore.shared.openSettingsWindow()
                    }
                }
            }
        }

        // Deterministic UI snapshots for CI/docs/debug: write PNGs of visible windows, then exit.
        // This is intentionally implemented without OS-level screen capture APIs to avoid Screen
        // Recording permission issues.
        if let dirPath = ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_SNAPSHOT_DIR"],
           !dirPath.isEmpty
        {
            let env = ProcessInfo.processInfo.environment
            let mode = env["TELEVYBACKUP_UI_SNAPSHOT_MODE"] ?? "timer"
            if mode == "timer" {
                let prefix = env["TELEVYBACKUP_UI_SNAPSHOT_PREFIX"]
                    ?? (env["TELEVYBACKUP_UI_DEMO_SCENE"] ?? "snapshot")
                let delayMs = Int(env["TELEVYBACKUP_UI_SNAPSHOT_DELAY_MS"] ?? "") ?? 1200
                let dir = URL(fileURLWithPath: dirPath, isDirectory: true)

                DispatchQueue.main.asyncAfter(deadline: .now() + Double(delayMs) / 1000.0) {
                    UISnapshot.captureVisibleWindows(to: dir, prefix: prefix)
                    Darwin.exit(0)
                }
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guiControlAudit("application.should-terminate")
        if terminationInProgress {
            return .terminateNow
        }

        let fullyStopDaemon: Bool
        if guiOnlyExitRequested {
            fullyStopDaemon = false
        } else if menuCompleteExitRequested {
            fullyStopDaemon = true
        } else if ModelStore.shared.hasEnabledSchedule() {
            let alert = NSAlert()
            alert.messageText = "Quit TelevyBackup?"
            alert.informativeText = "Scheduled backups are enabled. You can close the app and leave the daemon running, or stop scheduled backups completely."
            alert.addButton(withTitle: "Quit GUI")
            alert.addButton(withTitle: "Quit Completely")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                fullyStopDaemon = false
            case .alertSecondButtonReturn:
                let confirm = NSAlert()
                confirm.messageText = "Quit Completely?"
                confirm.informativeText = "This cancels active backups, stops the daemon, and disables scheduled backups."
                confirm.addButton(withTitle: "Quit Completely")
                confirm.addButton(withTitle: "Cancel")
                guard confirm.runModal() == .alertFirstButtonReturn else {
                    return .terminateCancel
                }
                fullyStopDaemon = true
            default:
                return .terminateCancel
            }
        } else {
            fullyStopDaemon = true
        }
        guiControlAudit(fullyStopDaemon ? "application.complete-exit" : "application.gui-only-exit")

        if !guiOnlyExitRequested {
            guard lifecycleGate.tryBegin(fullyStopDaemon ? "complete-exit" : "gui-only-exit") else {
                return .terminateCancel
            }
        }
        if !fullyStopDaemon && ModelStore.shared.hasGUIOwnedLocalJobs() {
            lifecycleGate.end()
            ModelStore.shared.reportMenuQuickActionError("GUI-only exit is unavailable while a local task is running")
            return .terminateCancel
        }

        let wasGuiOnlyExitRequested = guiOnlyExitRequested
        guard ModelStore.shared.unmountAllBrowseVolumesForTermination() else {
            guiControlAudit("application.termination-blocked-by-browse-cleanup")
            terminationInProgress = false
            guiOnlyExitRequested = false
            menuCompleteExitRequested = false
            if !wasGuiOnlyExitRequested {
                lifecycleGate.end()
            }
            ModelStore.shared.reportMenuQuickActionError(
                "A Finder backup volume is still closing. Try quitting again after it disappears."
            )
            return .terminateCancel
        }
        guiControlAudit("application.termination-started")
        terminationInProgress = true
        if !fullyStopDaemon {
            if let failure = ModelStore.shared.stopRuntimeResources(fullyStopDaemon: false) {
                guiControlAudit("application.termination-failed")
                terminationInProgress = false
                guiOnlyExitRequested = false
                lifecycleGate.end()
                ModelStore.shared.reportMenuQuickActionError(failure)
                return .terminateCancel
            }
            guiControlAudit("application.termination-approved")
            return .terminateNow
        }

        if fullyStopDaemon {
            ModelStore.shared.beginDaemonShutdownPresentation()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            guiControlAudit("application.runtime-stop-started")
            let failure = ModelStore.shared.stopRuntimeResources(fullyStopDaemon: fullyStopDaemon)
            guiControlAudit("application.runtime-stop-finished")
            if let failure {
                guiControlAudit("application.termination-failed")
                sender.reply(toApplicationShouldTerminate: false)
                DispatchQueue.main.async {
                    self.terminationInProgress = false
                    self.guiOnlyExitRequested = false
                    self.menuCompleteExitRequested = false
                    self.lifecycleGate.end()
                    ModelStore.shared.restoreRuntimeResourcesAfterFailedDaemonShutdown()
                    ModelStore.shared.finishDaemonShutdownPresentation(error: failure)
                }
            } else {
                guiControlAudit("application.termination-approved")
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        guiControlAudit("application.will-terminate")
        guiControlServer?.markStopped()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        persistentWindowCoordinator?.applicationDidBecomeActive()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if persistentWindowCoordinator?.handleDockReopen(hasVisibleWindows: flag) == true {
            return true
        }
        showPopover(nil)
        return true
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        persistentWindowCoordinator?.noteStatusItemActivation()
        if NSApp.currentEvent?.type == .rightMouseUp {
            closePopover(sender)
            showQuickActionMenu()
            return
        }
        togglePopover(sender)
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            closePopover(sender)
        } else {
            showPopover(sender)
        }
    }

    private func schedulePopoverResize() {
        if popoverResizeScheduled { return }
        popoverResizeScheduled = true
        // Defer by one runloop tick so SwiftUI has a chance to apply any state/layout changes
        // (e.g. Targets list measurement updates).
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.popoverResizeScheduled = false
            self.applyPopoverSizeThatFits()
        }
    }

    private func applyPopoverSizeThatFits() {
        guard let host = popoverHost else { return }
        let height = PopoverAutoSize.clampedHeightThatFits(host)
        if popover.contentSize.width == PopoverAutoSize.width,
           abs(popover.contentSize.height - height) < PopoverAutoSize.updateThreshold
        {
            return
        }
        popover.contentSize = NSSize(width: PopoverAutoSize.width, height: height)
    }

    private func showPopover(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        persistentWindowCoordinator?.noteStatusItemActivation()
        if ProcessInfo.processInfo.environment["TELEVYBACKUP_UI_DEMO"] != "1" {
            // Never block the click on daemon startup or IPC readiness: the popover renders the
            // snapshot it already has while recovery runs on a background queue.
            ModelStore.shared.recoverRuntimeFromPopover()
        }
        NSApp.activate(ignoringOtherApps: true)
        appearanceOverride.apply(to: popover)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        configurePopoverWindowIfNeeded()
        schedulePopoverResize()
    }

    private func closePopover(_ sender: Any?) {
        popover.performClose(sender)
    }

    private func guiControlRegistrationIsDisabled() -> Bool {
        let env = ProcessInfo.processInfo.environment
        return env["TELEVYBACKUP_UI_DEMO"] == "1" || env["TELEVYBACKUP_UI_SNAPSHOT_DIR"] != nil
    }

    #if TELEVYBACKUP_GUI_LIFECYCLE_TESTING
    private func scheduleCompleteExitForLifecycleTestIfRequested() {
        guard ProcessInfo.processInfo.environment["TELEVYBACKUP_TEST_COMPLETE_EXIT"] == "1" else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self, !self.terminationInProgress else { return }
            self.menuCompleteExitRequested = true
            NSApp.terminate(nil)
        }
    }
    #endif

    private func requestGuiOnlyExitFromControlPlane() -> GuiQuitDecision {
        if Thread.isMainThread {
            return beginGuiOnlyExitFromControlPlane()
        }
        var decision: GuiQuitDecision = .unavailable("GUI main loop is unavailable")
        DispatchQueue.main.sync {
            decision = self.beginGuiOnlyExitFromControlPlane()
        }
        return decision
    }

    private func beginGuiOnlyExitFromControlPlane() -> GuiQuitDecision {
        guard !terminationInProgress else {
            return .busy("GUI termination is already in progress")
        }
        guard NSApp.modalWindow == nil,
              !NSApp.windows.contains(where: { $0.attachedSheet != nil || $0.isDocumentEdited })
        else {
            return .busy("GUI has an active sheet or unsaved settings")
        }
        guard !ModelStore.shared.hasGUIOwnedLocalJobs() else {
            return .busy("GUI owns a local command that must finish or be cancelled first")
        }
        guard lifecycleGate.tryBegin("gui-only-exit") else {
            return .busy("GUI lifecycle operation is already in progress")
        }
        guiOnlyExitRequested = true
        guiControlAudit("gui-only-exit.scheduled")
        DispatchQueue.main.async {
            guiControlAudit("gui-only-exit.terminate")
            NSApp.terminate(nil)
        }
        return .accepted
    }

    private func showQuickActionMenu() {
        guard let button = statusItem?.button else { return }
        let model = ModelStore.shared
        let state = model.menuBackupControlState(lifecycleBusy: lifecycleGate.isBusy || terminationInProgress)
        let menu = NSMenu()
        menu.addItem(makeMenuItem("Backup", action: #selector(quickBackup(_:)), enabled: state == .backupAvailable))
        menu.addItem(makeMenuItem("Stop Backup", action: #selector(quickStopBackup(_:)), enabled: state == .stopAvailable))
        menu.addItem(.separator())

        let browseEntries = model.snapshotBrowseMenuEntries()
        menu.addItem(makeTargetActionMenuItem(
            "Browse Backups in Finder",
            entries: browseEntries,
            action: #selector(quickBrowseBackups(_:)),
            enabled: { $0.browseEnabled }
        ))
        let ejectEntries = browseEntries.filter(\.showsEject)
        if !ejectEntries.isEmpty {
            menu.addItem(makeTargetActionMenuItem(
                "Eject Backup Volume",
                entries: ejectEntries,
                action: #selector(quickEjectBackupVolume(_:)),
                enabled: { $0.ejectEnabled }
            ))
        }
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Main Window", action: #selector(quickOpenMainWindow(_:)), enabled: !terminationInProgress))
        menu.addItem(makeMenuItem("Settings", action: #selector(quickOpenSettings(_:)), enabled: !terminationInProgress))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Quit GUI", action: #selector(quickQuitGUI(_:)), enabled: !lifecycleGate.isBusy && !terminationInProgress))
        menu.addItem(makeMenuItem("Quit Completely", action: #selector(quickQuitCompletely(_:)), enabled: !lifecycleGate.isBusy && !terminationInProgress))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    private func makeMenuItem(_ title: String, action: Selector, enabled: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        return item
    }

    private func makeTargetActionMenuItem(
        _ title: String,
        entries: [SnapshotBrowseMenuEntry],
        action: Selector,
        enabled: (SnapshotBrowseMenuEntry) -> Bool
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for entry in entries {
            let targetItem = makeMenuItem(entry.title, action: action, enabled: enabled(entry))
            targetItem.representedObject = entry.id
            submenu.addItem(targetItem)
        }
        item.submenu = submenu
        item.isEnabled = !entries.isEmpty
        return item
    }

    private func targetID(from sender: Any?) -> String? {
        (sender as? NSMenuItem)?.representedObject as? String
    }

    @objc private func quickBackup(_ sender: Any?) {
        ModelStore.shared.triggerMenuBackupNowAllEnabled()
    }

    @objc private func quickStopBackup(_ sender: Any?) {
        ModelStore.shared.triggerMenuStopBackup()
    }

    @objc private func quickBrowseBackups(_ sender: Any?) {
        guard let targetId = targetID(from: sender) else { return }
        browseTargetFromMenu(targetId: targetId)
    }

    @objc private func quickEjectBackupVolume(_ sender: Any?) {
        guard let targetId = targetID(from: sender) else { return }
        let model = ModelStore.shared
        model.unmountTargetInFinder(targetId: targetId) { result in
            switch result {
            case .success:
                model.showToast("Backup volume ejected", isError: false)
            case let .failure(error):
                model.reportMenuQuickActionError(controlFailureMessage(error))
            }
        }
    }

    private func browseTargetFromMenu(targetId: String, allowCachedCatalog: Bool = false) {
        let model = ModelStore.shared
        model.showToast(
            allowCachedCatalog ? "Preparing cached backup catalog…" : "Refreshing backup catalog…",
            isError: false
        )
        model.browseTargetInFinder(
            targetId: targetId,
            allowCachedCatalog: allowCachedCatalog
        ) { [weak self] result in
            switch result {
            case .success:
                model.showToast("Backup volume opened in Finder", isError: false)
            case let .failure(error):
                if !allowCachedCatalog, error.code == "snapshot.browse.catalog_refresh_unavailable" {
                    self?.promptBrowseCachedCatalog(targetId: targetId, failure: error)
                } else {
                    model.reportMenuQuickActionError(controlFailureMessage(error))
                }
            }
        }
    }

    private func promptBrowseCachedCatalog(targetId: String, failure: ControlRequestFailure) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t refresh backup catalog"
        alert.informativeText = controlFailureMessage(failure)
        alert.addButton(withTitle: "Browse Cached")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        browseTargetFromMenu(targetId: targetId, allowCachedCatalog: true)
    }

    @objc private func quickOpenMainWindow(_ sender: Any?) {
        ModelStore.shared.openMainWindow()
    }

    @objc private func quickOpenSettings(_ sender: Any?) {
        ModelStore.shared.openSettingsWindow()
    }

    @objc private func quickQuitGUI(_ sender: Any?) {
        switch beginGuiOnlyExitFromControlPlane() {
        case .accepted:
            break
        case let .busy(message), let .unavailable(message):
            ModelStore.shared.reportMenuQuickActionError(message)
            showPopover(nil)
        }
    }

    @objc private func quickQuitCompletely(_ sender: Any?) {
        if ModelStore.shared.hasEnabledSchedule() {
            let confirm = NSAlert()
            confirm.messageText = "Quit Completely?"
            confirm.informativeText = "This cancels active backups, stops the daemon, and disables scheduled backups."
            confirm.addButton(withTitle: "Quit Completely")
            confirm.addButton(withTitle: "Cancel")
            guard confirm.runModal() == .alertFirstButtonReturn else { return }
        }
        menuCompleteExitRequested = true
        NSApp.terminate(nil)
    }

    private func configurePopoverWindowIfNeeded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            guard let window = self.popover.contentViewController?.view.window else { return }
            self.appearanceOverride.apply(to: window)
            if window.isOpaque {
                window.isOpaque = false
            }
            if window.backgroundColor != .clear {
                window.backgroundColor = .clear
            }
        }
    }
}

#if TELEVYBACKUP_TESTING
extension AppDelegate {
    // Minimal wiring to exercise the production popover sizing pipeline in layout tests,
    // without creating status bar items or spawning side-effectful processes.
    func testing_setUpPopoverForSizingOnly(
        model: AppModel,
        appearanceOverride: AppAppearanceOverride = .system
    ) -> (popover: NSPopover, host: NSHostingController<AnyView>) {
        popover.behavior = .transient
        popover.animates = false
        popover.contentSize = NSSize(width: PopoverAutoSize.width, height: 460)
        appearanceOverride.apply(to: popover)

        let host = NSHostingController(
            rootView: AnyView(
                PopoverRootView()
                    .environment(\.appRuntime, model)
                    .environmentObject(model.statusStore)
                    .environmentObject(model.taskPresentationStore)
                    .appAppearanceOverride(appearanceOverride)
            )
        )
        _ = host.view // force view load
        popover.contentViewController = host
        popoverHost = host

        model.taskPresentationStore.$popoverResizeToken
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.schedulePopoverResize()
            }
            .store(in: &cancellables)

        schedulePopoverResize()
        return (popover: popover, host: host)
    }

    func testing_applyPopoverSizeThatFitsNow() {
        applyPopoverSizeThatFits()
    }
}
#endif

#if !TELEVYBACKUP_TESTING
@main
struct TelevyBackupApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = ModelStore.shared

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.openSettingsWindow() }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
#endif
