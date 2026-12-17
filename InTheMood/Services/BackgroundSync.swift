import BackgroundTasks
import UIKit

/// Keeps the library read ("Reading tempos…") going when the app isn't on
/// screen, two ways:
///
/// 1. **Carry on** (iOS 26+): when a read starts, the app asks iOS for a
///    continued-processing task. If you leave the app, the read keeps
///    running and iOS shows its progress, with a cancel button.
/// 2. **Later** (any iOS): if a read is left unfinished, the app asks for
///    background processing time. iOS picks the moment (typically while the
///    phone charges) and the read carries on without the app being opened.
///
/// Every round of a read is saved as it lands (FeatureCache), so each of
/// these just picks up where the last one stopped.
@MainActor
final class BackgroundSync {
    static let continueID = "com.jx3software.inthemood.sync.continue"
    static let laterID = "com.jx3software.inthemood.sync.later"
    /// Reads smaller than this finish in seconds; not worth a system banner.
    private static let minSongsForContinue = 80
    private static let unfinishedKey = "librarySyncUnfinished"

    private let services: ServiceSession
    private let mood: MoodSession

    /// A read was started and hasn't run to the end (kept across launches).
    private var unfinished: Bool {
        get { UserDefaults.standard.bool(forKey: Self.unfinishedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.unfinishedKey) }
    }
    /// iOS cut a background read short; carry on when the app is next opened.
    private var interrupted = false
    private var continueRegistered = false
    private var continueWatcher: Task<Void, Never>?

    /// Call once, before the app finishes launching (BGTaskScheduler's rule).
    init(services: ServiceSession, mood: MoodSession) {
        self.services = services
        self.mood = mood

        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.laterID, using: .main) { [weak self] task in
            guard let task = task as? BGProcessingTask else { return }
            MainActor.assumeIsolated { self?.runLater(task) }
        }
        services.onAnalysisRunning = { [weak self] running, songsLeft in
            self?.analysisChanged(running: running, songsLeft: songsLeft)
        }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.enteredBackground() }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        }
    }

    // MARK: - Read started / ended

    private func analysisChanged(running: Bool, songsLeft: Int) {
        if running {
            unfinished = true
            if songsLeft >= Self.minSongsForContinue, UIApplication.shared.applicationState == .active {
                requestContinue()
            }
        } else if songsLeft == 0 {
            unfinished = false
            interrupted = false
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.laterID)
        } else if !interrupted, UIApplication.shared.applicationState == .active {
            // Stopped from inside the app (Stop / Cancel / Disconnect): leave it be.
            unfinished = false
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.laterID)
        }
    }

    // MARK: - 1. Carry on after leaving the app (iOS 26+)

    private func requestContinue() {
        guard #available(iOS 26.0, *) else { return }
        if !continueRegistered {
            continueRegistered = BGTaskScheduler.shared.register(
                forTaskWithIdentifier: Self.continueID, using: .main
            ) { [weak self] task in
                guard let task = task as? BGContinuedProcessingTask else { return }
                MainActor.assumeIsolated { self?.runContinue(task) }
            }
        }
        guard continueRegistered else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.continueID,
            title: "Reading your library",
            subtitle: services.analysisStatus ?? "Finding every song's tempo"
        )
        // If iOS has no room right now, skip it: the read still runs while the app is open.
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request) }
        catch { NSLog("%@", "SYNC continue request refused: \(error.localizedDescription)") }
    }

    @available(iOS 26.0, *)
    private func runContinue(_ task: BGContinuedProcessingTask) {
        continueWatcher?.cancel()
        task.expirationHandler = { [weak self] in
            // iOS needs the time back, or you pressed its cancel button.
            Task { @MainActor in
                guard let self else { return }
                self.continueWatcher?.cancel()
                if self.mood.isPreparing {
                    self.interrupted = true
                    self.mood.stopPreparing()
                }
                task.setTaskCompleted(success: false)
            }
        }
        // Mirror the read's progress to iOS until it ends. (iOS ends tasks
        // that stop reporting progress.)
        continueWatcher = Task { [weak self] in
            while !Task.isCancelled, let self, self.mood.isPreparing {
                if let p = self.services.analysisProgress {
                    task.progress.totalUnitCount = Int64(max(p.total, 1))
                    task.progress.completedUnitCount = Int64(min(p.done, p.total))
                    task.updateTitle("Reading your library",
                                     subtitle: "\(p.done.formatted()) of \(p.total.formatted()) songs")
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled else { return }
            task.progress.completedUnitCount = task.progress.totalUnitCount
            task.setTaskCompleted(success: true)
        }
    }

    // MARK: - 2. Carry on later, without the app being opened

    private func enteredBackground() {
        guard unfinished || mood.isPreparing else { return }
        scheduleLater()
    }

    private func scheduleLater() {
        let request = BGProcessingTaskRequest(identifier: Self.laterID)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        do { try BGTaskScheduler.shared.submit(request) }
        catch { NSLog("%@", "SYNC later request refused: \(error.localizedDescription)") }
    }

    private func runLater(_ task: BGProcessingTask) {
        let work = Task { [weak self] () -> Bool in
            guard let self, self.services.isConnected else { return true }
            if self.mood.isPreparing {
                // A read is already going (the app was only suspended): let it run.
                while self.mood.isPreparing, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            } else {
                let source = self.services.source ?? .everything
                if self.services.tracks.isEmpty, !self.services.restoreSavedTracks(for: source) {
                    try? await self.services.loadTracks(for: source)
                }
                guard !Task.isCancelled, !self.services.tracks.isEmpty else { return false }
                await self.mood.prepare(tracks: self.services.tracks)
            }
            return !self.unfinished
        }
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                work.cancel()
                guard let self, self.mood.isPreparing else { return }
                self.interrupted = true
                self.mood.stopPreparing()
            }
        }
        Task { [weak self] in
            let done = await work.value
            // Not through yet: ask for another turn.
            if !done { self?.scheduleLater() }
            task.setTaskCompleted(success: done)
        }
    }

    // MARK: - Back in the app

    private func becameActive() {
        guard interrupted, !mood.isPreparing, services.isConnected, !services.tracks.isEmpty else { return }
        interrupted = false
        Task { await mood.prepare(tracks: services.tracks) }
    }
}
