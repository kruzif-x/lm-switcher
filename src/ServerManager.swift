// =============================================================================
//  ServerManager.swift
//  LM Switcher — the brain: model discovery, process lifecycle, persistence
// =============================================================================
//  Extracted from the former single-file LlamaMenubarApp.swift (audit A-1).
// =============================================================================

import SwiftUI
import AppKit
import Darwin
import CryptoKit
import UserNotifications


// MARK: - ServerManager
// -----------------------------------------------------------------------------
//  `ServerManager` is the heart of the app. It owns:
//   - The list of discovered models (`models`).
//   - The map of model-id -> runtime state (`modelStates`).
//   - The map of model-id -> running `Process` (`processes`).
//   - The persistent settings object (`settings`).
//   - The directory watcher (`directorySource` / `directoryFD`).
//
//  Marked `@Observable` (a Swift macro introduced in Swift 5.9) so any
//  SwiftUI view that references its properties auto-re-renders when they
//  change. No `@Published` boilerplate needed.
@Observable
class ServerManager {

    // MARK:   Threading invariant (A3)
    // -----------------------------------------------------------------------------
    //  `modelStates`, `processes`, `selected`, `models`, `recentAgentEvents`,
    //  and `switchingTo` are plain value/dictionary types. `@Observable` does
    //  NOT make them thread-safe — concurrent read/modify from a background
    //  queue while SwiftUI reads them on main is a data race.
    //
    //  This class's invariant: ALL mutation of these properties happens on the
    //  main thread. Background work (the `ps` spawn, the `Thread.sleep` poll,
    //  the `/slots` fetch) runs on `syncQueue` and hops back to main
    //  (`DispatchQueue.main.async`/`.sync`) before touching any state.
    //
    //  A3: rather than annotate the class `@MainActor` (which compiles but
    //  whose interaction with the existing `DispatchQueue.main.sync` hops can
    //  mask races via implicit runtime hops), we enforce the invariant with a
    //  debug-build assertion at every mutation entry point. This fails fast
    //  in development if a future change calls a mutator off-main, and
    //  compiles to nothing in release.
    @inline(__always)
    private func assertMain(_ ctx: String = #function) {
        #if DEBUG
        // dispatchPrecondition traps if the current queue is not main,
        // catching any future off-main mutation at development time. In
        // release builds the whole body is compiled out.
        dispatchPrecondition(condition: .onQueue(DispatchQueue.main))
        #endif
        _ = ctx   // referenced so #function is always used (avoids unused-warning in release)
    }

    // MARK:   Public state

    /// All models found on disk. Refreshed by `refreshModels()`.
    var models: [ModelEntry] = []
    /// Set of model IDs the user has ticked for loading.
    var selected: Set<String> = []

    /// Persisted global settings (models dir, port, ctx, etc.).
    var settings = AppSettings()

    /// Bumped to force SwiftUI view refresh for per-model override toggles.
    var refreshTrigger: Int = 0

    /// Rolling history of MCP agent actions, newest last, capped at 20.
    /// Populated by `consumeAgentEvents()`; read by the menu's Agent
    /// Activity view (redesign Phase 5).
    var recentAgentEvents: [AgentEvent] = []

    /// Set to the model ID being switched to, or nil when idle. Used by UI
    /// to disable buttons during the transition and show a "Switching…"
    /// indicator instead of Load. The atomic double-buffer switch spawns
    /// the new model first (on a fresh port), waits for it to be ready on ~5s
    /// timeout, then unloads old models only if the new one is healthy.
    var switchingTo: String? = nil

    // MARK:   Private state

    /// Per-model runtime state, keyed by `ModelEntry.id`.
    private var modelStates: [String: ModelState] = [:]

    /// Processes we started ourselves, keyed by `ModelEntry.id`.
    /// (Externally-launched processes are tracked in `modelStates` but
    /// not here, because we have no `Process` object for them.)
    private var processes: [String: Process] = [:]

    /// mlx-serve: generation counter per model for in-flight
    /// `/v1/load-model` requests. A stop (or a newer load) bumps it so a
    /// completion from a superseded request can never resurrect the row.
    /// Main-thread only.
    private var mlxServeLoadEpoch: [String: Int] = [:]

    /// mlx-serve: models whose in-flight load was superseded by a stop.
    /// When that load nevertheless lands resident server-side, the
    /// completion fires ONE follow-up unload so the user's last action
    /// (stop) wins. Main-thread only.
    private var mlxServePendingUnload: Set<String> = []

    /// Whether the last `ps`-sync got a clean residency read from the
    /// mlx-serve server. Written on `syncQueue` before the merge hop, read
    /// on main inside `mergeExternalStates`; when false, an absent entry
    /// must NOT be read as "model unloaded" (probe failed, not truth).
    @ObservationIgnored
    private var mlxServeResidencyKnown = false

    /// sushi: mirror of the mlx-serve in-flight machinery (epoch +
    /// pending-unload + residency-known) — same shared-server semantics,
    /// independent state.
    private var sushiLoadEpoch: [String: Int] = [:]
    private var sushiPendingUnload: Set<String> = []
    private var sushiResidencyKnown = false

    /// Strata: ONE server per run config, so the epoch/pending-unload pair
    /// guards a single row rather than a shared store. Kept separate from
    /// sushi's on purpose — the two backends share no process.
    private var strataLoadEpoch: [String: Int] = [:]
    private var strataPendingUnload: Set<String> = []

    /// oMLX: mirror of the mlx-serve in-flight machinery (epoch +
    /// pending-unload + residency-known) — same shared-server semantics,
    /// independent state. ONE `omlx serve` process serves every model
    /// under its root and loads them lazily, so process liveness says
    /// nothing about a given model; residency (GET /v1/models/status)
    /// is the truth (2026-10-09).
    private var omlxLoadEpoch: [String: Int] = [:]
    private var omlxPendingUnload: Set<String> = []
    @ObservationIgnored
    private var omlxResidencyKnown = false

    /// Serial queue used for the periodic `ps` reconciliation. Running the
    /// `Process` spawn and pipe reads on a background queue prevents a slow
    /// or hung `ps` from blocking the main thread (which would freeze the
    /// entire menu bar app).
    private let syncQueue = DispatchQueue(label: "local.llama-menubar.sync")

    /// The repeating timer that triggers `syncWithRunningProcesses`. Held
    /// so it can be invalidated on deinit / settings changes if needed.
    @ObservationIgnored
    private var syncTimer: DispatchSourceTimer?

    // MARK:   Sleep / wake
    //
    //  When macBook sleeps, the I/O subsystem suspends and our
    //  `O_EVTONLY` file descriptor (used by `directorySource`) becomes
    //  invalid. If left intact, the DispatchSource may fire spurious
    //  events on the stale FD, or silently stop working. Additionally,
    //  child processes (llama-server / mlx_lm.server) may be killed by
    //  the OS during deep sleep under memory pressure, leaving stale
    //  PIDs in `modelStates`.
    //
    //  We handle this by listening to `NSWorkspace.willSleepNotification`
    //  and `didWakeNotification`:
    //   - onSleep: tear down the watcher + timer before I/O suspends
    //   - onWake:  recreate both on fresh FDs and reconcile process state

    /// Notification observer tokens for sleep/wake. Stored so we can
    /// remove them in `deinit`. The notification center does not retain
    /// block-based observers, so we must hold the token ourselves.
    @ObservationIgnored
    private var sleepObserver: Any?
    @ObservationIgnored
    private var wakeObserver: Any?

    // MARK:   Single-instance guard

    /// File descriptor holding the single-instance advisory lock. Static so
    /// it lives for the whole process and the lock is never released early.
    /// `@ObservationIgnored` is unnecessary on a `static`.
    private static var singleInstanceFD: Int32 = -1

    /// Attempt to take an exclusive, non-blocking advisory lock on a
    /// well-known file. Returns `true` if this process got the lock (it's
    /// the only instance), `false` if another instance already holds it.
    ///
    /// Uses `flock(LOCK_EX | LOCK_NB)`. The lock is associated with the
    /// open file description and is released automatically when the process
    /// exits (clean quit, crash, or kill), so a stale lock file never
    /// blocks a future launch. We keep the fd in a static to avoid closing
    /// it — closing would drop the lock.
    static func acquireSingleInstanceLock() -> Bool {
        let lockPath = NSTemporaryDirectory() + "lm-switcher.lock"
        // A6 fix: O_NOFOLLOW refuses to open a symlink at the lock path,
        // closing a redirect vector where a local attacker who can write
        // the per-user temp dir points the lock file at an attacker-chosen
        // target. Mode 0o600 keeps the lock file owner-only (it never holds
        // sensitive data, but restrictive defaults are cheap). O_CREAT|O_RDWR
        // creates it if absent and opens read/write for the flock.
        let fd = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd != -1 else {
            // If we can't even open the lock file, fail open (allow launch)
            // rather than locking the user out of their own app.
            return true
        }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            singleInstanceFD = fd   // hold the lock for the process lifetime
            return true
        }
        close(fd)
        return false
    }

    // MARK:   Init / setup

    /// On construction:
    /// 1. Load persisted settings from `UserDefaults`.
    /// 2. Scan the models directory to populate `models`.
    /// 3. Start the file-system watcher.
    /// 4. Start a 3-second timer (on a private background serial queue)
    ///    that periodically reconciles our state with the actual set of
    ///    running `llama-server`/`mlx_lm.server` processes. Running the
    ///    `ps` spawn + pipe reads off the main thread is critical: a slow
    ///    `ps` (large process table, sleep/wake races) must not block the
    ///    main run loop, since that would freeze the menu bar UI.
    init() {
        // H-5 fix: single-instance guard. The LaunchAgent (RunAtLoad=true)
        // and a manual Launchpad/Spotlight open can both start the app,
        // producing two instances that fight over ports, both run the 3s
        // `ps` timer, and both write the same UserDefaults domain. Take an
        // exclusive advisory lock on a well-known file; if another instance
        // already holds it, terminate immediately. The fd is intentionally
        // leaked for the process lifetime so the lock is held until exit
        // (the kernel releases it automatically on process death).
        if !Self.acquireSingleInstanceLock() {
            // NSApp is still nil this early in the SwiftUI lifecycle (App.main()
            // instantiates the App struct before NSApplication exists), so a
            // force-unwrapped `NSApp.terminate(nil)` traps with SIGTRAP instead
            // of exiting — every second instance (double launch, second
            // `open -a`, raw-binary launch while the app runs) died with a
            // crash report. Optional-chain it: nothing to terminate yet anyway.
            NSApp?.terminate(nil)
            // terminate() is async; hard-exit so we don't continue init.
            exit(0)
        }

        loadSettings()
        refreshModels()
        startWatching()
        startSyncTimer()

        // Register sleep/wake observers. Both fire on the main queue
        // (matching the watcher/timer queues they manage), and use
        // [weak self] to avoid a retain cycle — the notification center
        // does not retain block observers, but the closure could
        // otherwise keep `self` alive past its useful lifetime.
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.onSleep()
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.onWake()
        }
    }

    /// Start (or restart) the periodic `ps` reconciliation. Using a
    /// `DispatchSourceTimer` on a background queue keeps the spawn + pipe
    /// reads off the main thread, so a slow `ps` can no longer freeze the
    /// UI.
    private func startSyncTimer() {
        syncTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: syncQueue)
        // First fire after 3s, then every 3s. Adding a tiny leeway keeps
        // the timer from waking the CPU unnecessarily while still feeling
        // responsive.
        timer.schedule(deadline: .now() + 3.0, repeating: 3.0, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            self?.syncWithRunningProcesses()
        }
        timer.resume()
        syncTimer = timer
    }

    /// Called just before the system goes to sleep. Tear down the file
    /// system watcher (its FD is invalid after I/O suspension) and cancel
    /// the sync timer so `ps` isn't spawned during the transition.
    ///
    /// Cancelling the DispatchSource stops it from firing; we also nil
    /// the references so `onWake()` (or any later `startWatching()` /
    /// `startSyncTimer()` call) starts cleanly with a fresh instance.
    private func onSleep() {
        directorySource?.cancel()
        directorySource = nil
        syncTimer?.cancel()
        syncTimer = nil
    }

    /// Called after the system wakes from sleep. Recreate the file system
    /// watcher on a fresh FD and restart the sync timer. Then reconcile
    /// process state — child processes may have been killed by the OS
    /// during sleep, so we detect dead PIDs and update the UI.
    ///
    /// Recreate from scratch (rather than trying to resume) because the
    /// old FD is invalid after I/O suspension, and a cancelled
    /// `DispatchSource` cannot be resumed — only recreated.
    private func onWake() {
        startWatching()
        startSyncTimer()
        // Reconcile immediately on a background utility queue so the
        // user gets instant feedback (no 3-second wait for the next
        // timer tick). The ps scan + `kill(pid, 0)` checks run off the
        // main thread; only the final `mergeExternalStates` mutation
        // hops back to main, so the UI stays responsive.
        // H-1 fix: route the wake-time reconcile through the SAME serial
        // `syncQueue` the periodic timer uses, instead of a fresh
        // `DispatchQueue.global` worker. Two concurrent `ps` scans mutating
        // the shared `modelStates`/`processes` dicts is a data race; the
        // serial queue guarantees they never overlap. The final state
        // mutation still hops to main inside `syncWithRunningProcesses`.
        syncQueue.async { [weak self] in
            self?.syncWithRunningProcesses()
        }
    }

    // MARK:   File-system watcher
    //
    //  We use `DispatchSource.makeFileSystemObjectSource` to watch the
    //  PARENT of the models directory. Watching the directory itself
    //  doesn't fire on changes to its subdirectories, so we watch one
    //  level up and re-scan on every change.

    /// The file descriptor for the directory we're watching.
    /// `@ObservationIgnored`: never read by a SwiftUI view, so it must not
    /// add observation overhead (L-6).
    @ObservationIgnored
    private var directoryFD: Int32 = -1

    /// The dispatch source for the file-system events.
    @ObservationIgnored
    private var directorySource: DispatchSourceFileSystemObject?

    /// Pending debounced refresh work item (M-7). The watcher observes the
    /// PARENT of the models dir (a DispatchSource limitation), so unrelated
    /// changes anywhere in the parent fire events. Rather than re-scan on
    /// every event, we coalesce a burst into a single refresh ~300ms after
    /// the last event.
    @ObservationIgnored
    private var pendingRefresh: DispatchWorkItem?

    /// Start (or restart) watching the models directory.
    func startWatching() {
        // Cancel any prior watcher and close its file descriptor. Without
        // this, repeated calls would leak file descriptors.
        directorySource?.cancel()
        if directoryFD >= 0 {
            close(directoryFD)
            directoryFD = -1
        }

        let dir = URL(fileURLWithPath: settings.modelsDir)
        // Watch the parent so we also see changes to subdirectories
        // (a fresh .gguf file appearing in ~/models/gguf/).
        let watchURL = dir.deletingLastPathComponent()

        // `O_EVTONLY` is a macOS extension that opens the file/folder
        // for monitoring only (no read/write permissions needed).
        let fd = open(watchURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        directoryFD = fd

        // Subscribe to "interesting" events: anything that could mean the
        // directory contents changed.
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: .main
        )

        // On any event, schedule a debounced re-scan (M-7). The parent-dir
        // watch fires on unrelated changes too, so we cancel any pending
        // refresh and reschedule — a burst of events collapses into one
        // `refreshModels()` ~300ms after the last event. SwiftUI re-renders
        // views observing `manager.models` automatically.
        src.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.pendingRefresh?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.refreshModels()
            }
            self.pendingRefresh = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }

        // On cancellation (e.g. when `startWatching` is called again), close
        // the file descriptor.
        src.setCancelHandler { [weak self] in
            guard let self = self else { return }
            if self.directoryFD >= 0 {
                close(self.directoryFD)
                self.directoryFD = -1
            }
        }

        src.resume()
        directorySource = src
    }

    /// Deinit: ensure the watcher and sync timer are torn down so we don't
    /// leak the FD or keep firing on a dead `self`.
    deinit {
        pendingRefresh?.cancel()
        directorySource?.cancel()
        syncTimer?.cancel()
        // Explicitly remove block-based observers — the notification
        // center does not auto-remove them, so failing to do this leaks
        // the observer tokens and keeps the closure (and any captured
        // objects like `[weak self]`) alive past the lifetime of `self`.
        if let obs = sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    // MARK: - State queries
    // ----------------------------------------------------------------------------
    //  Computed properties used by the UI. Kept simple and synchronous.

    /// Are any models currently loaded? Used to enable/disable buttons and
    /// to color the menu bar icon.
    var anyRunning: Bool {
        !modelStates.values.filter { $0.isRunning }.isEmpty
    }

    /// Longer text shown at the bottom of the menu, e.g. "2 on :8080, 8081".
    var summaryText: String {
        let running = modelStates.filter { $0.value.isRunning }
        if running.isEmpty { return "All stopped" }
        // L-2 fix: sort ports numerically, not lexicographically. String
        // sort would order e.g. 8080, 808, 8090 as "808, 8080, 8090".
        let ports = running.values.map { $0.port }.sorted().map(String.init).joined(separator: ", ")
        return "\(running.count) on :\(ports)"
    }

    /// Look up the runtime state for a model. Returns a default
    /// `ModelState()` if we have no record of it (i.e. it's not running).
    func state(for model: ModelEntry) -> ModelState {
        modelStates[model.id] ?? ModelState()
    }

    // MARK: - Per-model port/ctx persistence
    //
    //  Per-model port and context size are stored in `UserDefaults` under
    //  `model.<id-hash>.port` and `model.<id-hash>.ctx`. Using the id hash
    //  (not the path) keeps the key short and stable across path renames
    //  (since `ModelEntry.id` is the path, but its `hashValue` is what
    //  we serialize).

    /// Get the saved per-model port (0 if none set).
    func perModelPort(for model: ModelEntry) -> Int {
        UserDefaults.standard.integer(forKey: perModelKey("port", model: model))
    }

    /// Set the per-model port.
    func setPerModelPort(_ port: Int, for model: ModelEntry) {
        UserDefaults.standard.set(port, forKey: perModelKey("port", model: model))
    }

    /// Get the saved per-model context size, or fall back to the default.
    func perModelCtxSize(for model: ModelEntry) -> Int {
        let stored = UserDefaults.standard.integer(forKey: perModelKey("ctx", model: model))
        if stored > 0 { return stored }
        return settings.defaultCtxSize
    }

    /// Set the per-model context size.
    func setPerModelCtxSize(_ ctx: Int, for model: ModelEntry) {
        UserDefaults.standard.set(ctx, forKey: perModelKey("ctx", model: model))
    }

    /// Build a UserDefaults key for a given per-model attribute.
    /// Uses the first 12 hex chars of the MD5 of the path — stable across
    /// restarts (unlike String.hashValue which is randomized per process).
    private func perModelKey(_ suffix: String, model: ModelEntry) -> String {
        let data = Data(model.id.utf8)
        let digest = Insecure.MD5.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "model.\(hex.prefix(12)).\(suffix)"
    }

    /// Compute the model hash prefix (first 12 hex chars of MD5 of model.id).
    /// Used by cleanStalePerModelKeys to identify which model.* keys to keep.
    private func perModelHashPrefix(_ model: ModelEntry) -> String {
        let data = Data(model.id.utf8)
        let digest = Insecure.MD5.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(12))
    }

    // MARK:   Per-model override enable/disable

    /// Whether per-model override is enabled for this model.
    /// When true, per-model settings are used instead of global defaults.
    func perModelOverrideEnabled(for model: ModelEntry) -> Bool {
        UserDefaults.standard.bool(forKey: perModelKey("overrideEnabled", model: model))
    }

    /// Enable or disable per-model overrides for this model.
    func setPerModelOverride(_ enabled: Bool, for model: ModelEntry) {
        UserDefaults.standard.set(enabled, forKey: perModelKey("overrideEnabled", model: model))
    }

    // MARK:   Generic per-model setting getters/setters

    /// Generic getter for a per-model setting. Uses the per-model UserDefaults key
    /// and falls back to the provided default.
    /// - Parameters:
    ///   - key: The setting name (e.g. "temperature", "topP")
    ///   - defaultValue: Fallback value when no per-model value is stored
    ///   - model: The model to look up
    /// - Returns: The per-model value, or `defaultValue` if none set
    func perModelSetting<T>(_ key: String, default defaultValue: T, for model: ModelEntry) -> T {
        let ud = UserDefaults.standard
        let fullKey = perModelKey(key, model: model)
        if T.self == Bool.self {
            return (ud.object(forKey: fullKey) as? Bool).map { $0 as! T } ?? defaultValue
        }
        return (ud.object(forKey: fullKey) as? T) ?? defaultValue
    }

    /// Generic setter for a per-model setting.
    /// - Parameters:
    ///   - value: The value to store
    ///   - model: The model to set it for
    ///   - key: The setting name (e.g. "temperature", "topP")
    func setPerModelSetting<T>(_ value: T, for model: ModelEntry, key: String) {
        UserDefaults.standard.set(value, forKey: perModelKey(key, model: model))
    }

    /// Check if a per-model key exists (object is present, not just default).
    func perModelSettingExists(_ key: String, for model: ModelEntry) -> Bool {
        UserDefaults.standard.object(forKey: perModelKey(key, model: model)) != nil
    }

    // MARK:   Per-model reset and cleanup

    /// Remove ALL per-model settings for a model (including overrideEnabled).
    /// This effectively resets the model to use global settings.
    func resetPerModel(for model: ModelEntry) {
        let hashPrefix = perModelHashPrefix(model)
        let prefix = "model.\(hashPrefix)."
        let allKeys = Array(UserDefaults.standard.dictionaryRepresentation().keys)
        for key in allKeys where key.hasPrefix(prefix) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Remove stale per-model UserDefaults keys for models no longer in the
    /// scan directory. Called at the end of refreshModels() to garbage-collect
    /// keys from deleted or moved model files.
    func cleanStalePerModelKeys() {
        let validHashes = Set(models.map { perModelHashPrefix($0) })
        // M-5 fix: filter to our `model.` namespace up front so we iterate
        // only our own keys, not the hundreds of unrelated system/other-app
        // keys that `dictionaryRepresentation()` returns. Keeps the
        // main-thread work during a file-watcher refresh small.
        let ourKeys = UserDefaults.standard.dictionaryRepresentation().keys
            .filter { $0.hasPrefix("model.") }
        for key in ourKeys {
            // Match keys of the form "model.<12hex>.<suffix>"
            let parts = key.split(separator: ".")
            // parts[0] = "model", parts[1] = hash, parts[2] = suffix
            guard parts.count >= 3 else { continue }
            let hash = String(parts[1])
            if !validHashes.contains(hash) {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    // MARK:   Context size helpers

    /// Parse context size input: "8k" → 8192, "12k" → 12288, "4096" → 4096.
    /// Returns nil on invalid input.
    func parseCtxInput(_ s: String) -> Int? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if trimmed.lowercased().hasSuffix("k") {
            let num = String(trimmed.dropLast())
            guard let v = Double(num), v > 0 else { return nil }
            return Int(v * 1024)
        }
        guard let v = Int(trimmed), v > 0 else { return nil }
        return v
    }

    /// Format context for display: 8192 → "8k", 12288 → "12k", 5000 → "5000".
    func formatCtxDisplay(_ n: Int) -> String {
        guard n > 0, n % 1024 == 0 else { return "\(n)" }
        return "\(n / 1024)k"
    }

    // MARK: - Model discovery (recursive)
    // ----------------------------------------------------------------------------
    //  `refreshModels` is the entry point; it walks the models directory
    //  recursively, classifying each file/dir as a model or not, and
    //  building a deduplicated, sorted list of `ModelEntry` values.

    /// Re-scan the models directory and update `self.models`.
    func refreshModels() {
        let dir = URL(fileURLWithPath: settings.modelsDir)
        guard FileManager.default.fileExists(atPath: dir.path) else {
            // Directory doesn't exist (yet) — show no models.
            models = []
            return
        }
        var entries: [ModelEntry] = []
        // Recursive scan. We pass `baseDir` (currently unused) for
        // future expansion — e.g. computing relative paths for display.
        scanDirectory(dir, into: &entries, baseDir: dir)
        // Extra roots: same recursive GGUF/MLX scan, deduplicated below by id.
        // Lets a local-only model directory coexist with an external root.
        for extra in settings.extraModelsDirs {
            let p = (extra as NSString).expandingTildeInPath
            let u = URL(fileURLWithPath: p).standardizedFileURL
            if u.path == dir.standardizedFileURL.path { continue }
            guard FileManager.default.fileExists(atPath: u.path) else { continue }
            scanDirectory(u, into: &entries, baseDir: u)
        }
        // oMLX models live under their own root (one server, many models).
        // Skip when the root is empty or identical to modelsDir (the scan
        // above already picked them up as MLX-style dirs).
        let omlxDir = URL(fileURLWithPath: resolvedOmlxModelDir())
        if omlxDir.path != dir.path,
           FileManager.default.fileExists(atPath: omlxDir.path) {
            omlxEntries(at: omlxDir, depth: 0, into: &entries)
        }
        // DS4 (DwarfStar) models: curated GGUFs in their own directory
        // (one server per model). The directory default is the ds4-metal
        // checkout's gguf/ folder; ggufEntry() excludes that tree from
        // the generic GGUF scan, so ds4Entries() is the single owner.
        let ds4Dir = URL(fileURLWithPath: resolvedDs4ModelDir())
        if FileManager.default.fileExists(atPath: ds4Dir.path) {
            ds4Entries(at: ds4Dir, into: &entries)
        }
        // mlx-serve (ddalcu) models live under their own store root; ONE
        // shared server serves them all (loading on demand by name).
        let mlxServeDir = URL(fileURLWithPath: resolvedMlxServeModelDir())
        if mlxServeDir.path != dir.path,
           FileManager.default.fileExists(atPath: mlxServeDir.path) {
            mlxServeEntries(at: mlxServeDir, depth: 0, into: &entries)
        }
        // sushi (beamivalice/sushi) models live under their own store
        // root; ONE shared server serves them all (loading on demand by
        // name) — same shape as mlx-serve.
        let sushiDir = URL(fileURLWithPath: resolvedSushiModelDir())
        if sushiDir.path != dir.path,
           FileManager.default.fileExists(atPath: sushiDir.path) {
            sushiEntries(at: sushiDir, depth: 0, into: &entries)
        }
        // Strata (Niko1221/Strata): one run config per model
        // (`strata-<model>.json`) in the engine root — ONE server per
        // config, so each entry is its own process/port pair.
        let strataDir = URL(fileURLWithPath: resolvedStrataConfigDir())
        if strataDir.path != dir.path,
           FileManager.default.fileExists(atPath: strataDir.path) {
            strataEntries(at: strataDir, into: &entries)
        }
        // Splash (paperniuk/splash M1/M2 fork) packages live under the
        // engine's own install root (~/Library/Application Support/Splash/
        // models, org/model nesting) — OUTSIDE modelsDir entirely, so no
        // generic-scan exclusion is needed anywhere. ONE server per model.
        let splashDir = URL(fileURLWithPath: resolvedSplashModelDir())
        if splashDir.path != dir.path,
           FileManager.default.fileExists(atPath: splashDir.path) {
            splashEntries(at: splashDir, depth: 0, into: &entries)
        }
        // MTPLX models are now discovered inline in scanDirectory()
        // Dedupe by id and sort alphabetically by name.
        var seen = Set<String>()
        models = entries.filter { seen.insert($0.id).inserted }
            .sorted { $0.name < $1.name }
        // Process state is reconciled by the background sync timer
        // (every 3s), NOT synchronously here. A blocking ps scan in
        // refreshModels() would freeze the main thread during init.
        // Clean up stale per-model UserDefaults keys for models no longer
        // in the scan directory (deleted, moved, or renamed models).
        cleanStalePerModelKeys()
    }

    /// Recursive directory walker. For each child of `dir`:
    ///   - Hidden files / directories: skip.
    ///   - Subdirectory: if it looks like an MLX model, add it; otherwise
    ///     recurse into it.
    ///   - `.gguf` file: add it as a GGUF model.
    private func scanDirectory(_ dir: URL, into entries: inout [ModelEntry], baseDir: URL, depth: Int = 0) {
        // M-6 fix: cap recursion depth so a symlink loop (e.g.
        // ~/models/link -> ~/models) can't recurse forever and hang the
        // main thread (the file watcher fires `refreshModels` on .main).
        // 12 levels is far deeper than any real model directory layout.
        guard depth < 12 else { return }
        let fm = FileManager.default
        // `skipsHiddenFiles` excludes dotfiles. `skipsPackageDescendants`
        // avoids descending into .app, .bundle, etc.
        guard let contents = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return }

        for url in contents {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            let name = url.lastPathComponent
            // Belt-and-suspenders: skip hidden.
            if name.hasPrefix(".") { continue }

            // Skip symlinks. A self-referential link (e.g. the common
            // `models -> /Users/<name>/models` inside the models dir) would
            // otherwise (a) feed the recursion a duplicate subtree and
            // (b) produce ModelEntry ids via the LINK path
            // (".../models/models/gguf/x.gguf") that never match the real
            // path llama-server reports in `ps` (".../models/gguf/x.gguf"),
            // so running models would never show as loaded. The depth cap
            // (M-6) stops infinite recursion, but skipping symlinks is the
            // correct fix: the real files are always reachable via the
            // non-symlink path during the same scan.
            let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
            if vals?.isSymbolicLink == true { continue }

            if isDir.boolValue {
                // Directory: try to interpret as an MLX model first;
                // if it doesn't look like one, recurse.
                if let entry = mlxEntry(at: url, baseDir: baseDir) {
                    entries.append(entry)
                } else {
                    // Trees owned by a dedicated scan (oMLX, mlx-serve) must
                    // not be claimed here either: a mtplx_runtime.json pack
                    // staged inside the oMLX root is an oMLX model (its scan
                    // adds the row). Without this guard the same path is
                    // claimed twice — double-listed by the CLI/MCP surfaces
                    // and mislabelled [MTPLX] in the app (reproduced
                    // 2026-09-26 with a probe dir under ~/AI/models/omlx).
                    if url.path.hasPrefix(resolvedOmlxModelDir() + "/")
                        || url.path.hasPrefix(resolvedMlxServeModelDir() + "/")
                        || url.path.hasPrefix(resolvedSushiModelDir() + "/") {
                        continue
                    }
                    // MTPLX model? Check for mtplx_runtime.json.
                    // The MTP companion is detected separately in mlxEntry
                    // which returns nil when mtplx_runtime.json exists.
                    if let files = try? fm.contentsOfDirectory(atPath: url.path),
                       files.map({ $0.lowercased() }).contains("mtplx_runtime.json") {
                        entries.append(ModelEntry(
                            id: url.path,
                            name: url.lastPathComponent,
                            path: url,
                            backend: .mtplx
                        ))
                    } else {
                        scanDirectory(url, into: &entries, baseDir: baseDir, depth: depth + 1)
                    }
                }
            } else if url.pathExtension.lowercased() == "gguf" {
                // Regular .gguf file: classify and add.
                if let entry = ggufEntry(at: url, baseDir: baseDir) {
                    entries.append(entry)
                }
            }
        }
    }

    /// Classify a `.gguf` file as a model. Excludes:
    ///   - `mmproj-*.gguf`        — vision projection files, paired with
    ///                               a vision-capable base model. They're
    ///                               not standalone models; we auto-pair
    ///                               them in `findMmproj(for:)`.
    ///   - `mtp-*.gguf`           — multi-token prediction head files,
    ///                               paired with the base model. Excluded
    ///                               from the model list; loaded
    ///                               automatically by llama-server from
    ///                               model metadata when --mmproj is
    ///                               attached. Note: only the `mtp-`
    ///                               prefix is excluded; files containing
    ///                               `-mtp-` as an infix
    ///                               (e.g. `gemma-3-mtp-Q4_K_M.gguf`) are
    ///                               treated as regular models.
    ///   - `modernbert-embed-*.gguf` — embedding models used by the
    ///                                 gbrain system. Not a chat model.
    ///   - `dflash-*.gguf`           — DFlash block-diffusion drafter
    ///                                 files (e.g. Muse Glimmer's
    ///                                 dflash-kquant.gguf). Not standalone
    ///                                 models; auto-attached via
    ///                                 --spec-type draft-dflash.
    private func ggufEntry(at url: URL, baseDir: URL) -> ModelEntry? {
        let lname = url.lastPathComponent.lowercased()
        if lname.hasPrefix("mmproj-") { return nil }
        if lname.hasPrefix("mtp-") { return nil }
        if lname.hasPrefix("modernbert-embed-") { return nil }
        if lname.hasPrefix("dflash-") { return nil }
        // The DS4 curated directory is owned by the ds4 scan — those
        // GGUFs load only in ds4-server (backend .ds4), never as plain
        // GGUF entries (llama.cpp cannot read the ds4 packing).
        if url.path.hasPrefix(resolvedDs4ModelDir() + "/") { return nil }
        // Exclude MTP assistant heads (arch *-assistant) that are not
        // standalone models. Quick GGUF header read to check architecture.
        if let arch = readGgufArchitecture(url), arch.hasSuffix("-assistant") {
            return nil
        }
        return ModelEntry(
            id: url.path,
            name: url.lastPathComponent,
            path: url,
            backend: .gguf
        )
    }

    /// Classify a directory as an MLX model. An MLX model is a directory
    /// that contains BOTH `*.safetensors` (weights) and `config.json`
    /// (model configuration). The presence of both is a reliable
    /// heuristic — random data dirs won't have both.
    private func mlxEntry(at dir: URL, baseDir: URL) -> ModelEntry? {
        // The oMLX tree is owned by the omlx scan — skip it here so models
        // don't double-list (one server, backend .omlx, not .mlx).
        if dir.path.hasPrefix(resolvedOmlxModelDir() + "/") { return nil }
        // The mlx-serve store is owned by the mlxserve scan — skip it here
        // so its models don't double-list as plain MLX.
        if dir.path.hasPrefix(resolvedMlxServeModelDir() + "/") { return nil }
        // The sushi store is owned by the sushi scan — same rule.
        if dir.path.hasPrefix(resolvedSushiModelDir() + "/") { return nil }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil
        ) else { return nil }
        // Skip MTPLX models — they have mtplx_runtime.json and are
        // discovered by the inline MTPLX branch in scanDirectory().
        let names = contents.map { $0.lastPathComponent.lowercased() }
        if names.contains("mtplx_runtime.json") { return nil }
        let hasSafetensors = contents.contains { $0.pathExtension.lowercased() == "safetensors" }
        let hasConfig = contents.contains { $0.lastPathComponent.lowercased() == "config.json" }
        if hasSafetensors && hasConfig {
            // A vision pack carries a `processor_config.json` (image
            // preprocessing) or a `vision_config` block in config.json;
            // plain text MLX models carry neither. VLMs must launch in
            // mlx_vlm.server — mlx_lm.server rejects the architecture
            // (no vision tower / projector / image tokens).
            let hasProcessor = names.contains("processor_config.json")
            var hasVisionConfig = false
            if let data = try? Data(contentsOf: dir.appendingPathComponent("config.json")),
               let text = String(data: data, encoding: .utf8) {
                hasVisionConfig = text.contains("\"vision_config\"")
            }
            return ModelEntry(
                id: dir.path,
                name: dir.lastPathComponent,
                path: dir,
                backend: (hasProcessor || hasVisionConfig) ? .mlxvlm : .mlx
            )
        }
        return nil
    }

    // MARK: - oMLX backend

    /// Resolved oMLX model root (settings override, else `~/AI/models/omlx`).
    func resolvedOmlxModelDir() -> String {
        if !settings.omlxModelDir.isEmpty { return settings.omlxModelDir }
        return NSHomeDirectory() + "/AI/models/omlx"
    }

    /// Resolved oMLX binary (settings override, else known install paths).
    func resolvedOmlxServerPath() -> String {
        if !settings.omlxServerPath.isEmpty { return settings.omlxServerPath }
        let home = NSHomeDirectory()
        let candidates = [
            home + "/AI/envs/omlx-env/bin/omlx",   // documented venv install
            "/opt/homebrew/bin/omlx",
            "/usr/local/bin/omlx",
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return c
        }
        return "omlx"   // last resort: PATH lookup
    }

    /// Resolved MTPLX binary (settings override, else common pip install paths).
    func resolvedMtplxPath() -> String {
        if !settings.mtplxServerPath.isEmpty { return settings.mtplxServerPath }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("AI/envs/omlx-env/bin/mtplx").path,
            home.appendingPathComponent(".local/bin/mtplx").path,
            "/opt/homebrew/bin/mtplx",
            "/usr/local/bin/mtplx",
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return c
        }
        return "mtplx"   // last resort: PATH lookup
    }

    // MARK: - DS4 backend

    /// Resolved DS4 model directory (settings override, else the
    /// ds4-metal checkout's `gguf/` directory).
    func resolvedDs4ModelDir() -> String {
        if !settings.ds4ModelDir.isEmpty { return settings.ds4ModelDir }
        return NSHomeDirectory() + "/Projects/ds4-metal/gguf"
    }

    /// Resolved DS4 server binary (settings override, else the usual
    /// ds4-metal checkout, else PATH lookup).
    func resolvedDs4ServerPath() -> String {
        if !settings.ds4ServerPath.isEmpty { return settings.ds4ServerPath }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("Projects/ds4-metal/ds4-server").path,
            "/opt/homebrew/bin/ds4-server",
            "/usr/local/bin/ds4-server",
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return c
        }
        return "ds4-server"   // last resort: PATH lookup
    }

    /// Find the required external PLE n-gram sidecar for a model.
    /// Qwen3.8-Flash-Next models refuse to load without one; other DS4
    /// models don't use one. Returns the first `*PLE*.gguf` sitting next
    /// to the model file, or nil.
    private func findPleSidecar(for modelURL: URL) -> URL? {
        let lname = modelURL.lastPathComponent.lowercased()
        guard lname.contains("qwen3.8") else { return nil }
        let dir = modelURL.deletingLastPathComponent()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        ) else { return nil }
        for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let n = f.lastPathComponent.lowercased()
            if n.hasSuffix(".gguf") && n.contains("ple") { return f }
        }
        return nil
    }

    /// Scan the DS4 curated directory for model files. One server per
    /// model; the `ds4flash.gguf` convenience symlink and companion files
    /// (PLE sidecar, mmproj) are not models.
    private func ds4Entries(at root: URL, into entries: inout [ModelEntry]) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in contents {
            guard url.pathExtension.lowercased() == "gguf" else { continue }
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { continue }
            let lname = url.lastPathComponent.lowercased()
            if lname.hasPrefix("mmproj-") { continue }
            if lname.contains("-ple-") { continue }
            entries.append(ModelEntry(
                id: url.path,
                name: url.lastPathComponent,
                path: url,
                backend: .ds4
            ))
        }
    }

    /// Walk the oMLX model root (org/model nesting, max depth 2) and collect
    /// directories that look like models (config.json + *.safetensors).
    /// Unlike MLX entries these all share ONE server process on omlxPort.
    private func omlxEntries(at dir: URL, depth: Int, into entries: inout [ModelEntry]) {
        guard depth < 2 else { return }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in contents {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            if let files = try? fm.contentsOfDirectory(atPath: url.path),
               files.contains(where: { $0.lowercased() == "config.json" }),
               files.contains(where: { $0.lowercased().hasSuffix(".safetensors") }) {
                entries.append(ModelEntry(
                    id: url.path,
                    name: url.lastPathComponent,
                    path: url,
                    backend: .omlx
                ))
            } else {
                omlxEntries(at: url, depth: depth + 1, into: &entries)
            }
        }
    }

    /// Is an oMLX server currently healthy on the configured port?
    private func omlxServerHealthy() -> Bool {
        let port = settings.omlxPort > 0 ? settings.omlxPort : 8000
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return false }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) { ok = true }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 3.0)
        return ok
    }

    /// PID of a running oMLX server process, if any. The `omlx serve`
    /// CLI spawns an `omlx-server` worker that outlives the parent, so
    /// match both spellings.
    private func omlxServerPid() -> Int32? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "pgrep -f 'omlx[- ]serve' | head -1"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Int32(s)
        } catch { return nil }
    }

    /// Is an oMLX server answering on `port`? (Port-parameterized variant
    /// of `omlxServerHealthy()` used by `beginOmlxLoad`'s post-spawn wait.)
    private func omlxHealthy(port: Int) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) { ok = true }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 3.0)
        return ok
    }

    /// Server-side id oMLX uses for `model`: the store-relative path when
    /// the model sits under the oMLX root, else the folder name. (oMLX
    /// reports `id` = directory name for root-level models; nested
    /// org/model trees use the store-relative path.)
    private func omlxModelId(for model: ModelEntry) -> String {
        let root = resolvedOmlxModelDir()
        let p = model.path.path
        if p.hasPrefix(root + "/") { return String(p.dropFirst(root.count + 1)) }
        return model.path.lastPathComponent
    }

    /// IDs of the models oMLX currently reports as RESIDENT (GET
    /// /v1/models/status, `loaded == true`). ONE server serves every
    /// model under its root and loads them lazily, so "server is up"
    /// says nothing about a given model — residency is the truth. The
    /// plain /v1/models list carries no per-model loaded flag and is
    /// ASCII-sorted, so its order must never be read as truth. Returns
    /// nil when the probe failed: callers must not read "absent from a
    /// failed probe" as "unloaded".
    private func omlxLoadedModelIds(port: Int) -> Set<String>? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models/status") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        let sem = DispatchSemaphore(value: 0)
        var ids: Set<String>? = nil
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = obj["models"] as? [[String: Any]] else { return }
            var loaded = Set<String>()
            for m in arr where (m["loaded"] as? Bool) == true {
                if let id = m["id"] as? String { loaded.insert(id) }
            }
            ids = loaded
        }.resume()
        _ = sem.wait(timeout: .now() + 3.0)
        return ids
    }

    /// POST `/v1/models/<id>/load` or `/unload` to the oMLX server.
    /// `/load` is SYNCHRONOUS server-side — it answers only once the
    /// model is resident — so the timeout must cover a real load (tens
    /// of seconds for a large oQ4e). Unloading an already-unloaded model
    /// answers 400 ("Model not loaded"), which is the desired end state.
    private func postOmlx(_ action: String, modelId: String, port: Int,
                          timeout: TimeInterval) -> Bool {
        guard let enc = modelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "http://127.0.0.1:\(port)/v1/models/\(enc)/\(action)") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse {
                ok = (200..<300).contains(http.statusCode)
                    || (action == "unload" && http.statusCode == 400)
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 1.0)
        return ok
    }

    /// Make `model` resident on the shared oMLX server WITHOUT blocking
    /// the UI. `/v1/models/<id>/load` answers only once the model is
    /// loaded, so this runs on a background queue and applies the result
    /// on main: success marks the row running (pid/port from the shared
    /// process), failure records `lastError` so the row explains itself.
    /// `waitForHealth` polls the port first — used right after spawning
    /// the server, when it is not answering yet.
    private func beginOmlxLoad(_ model: ModelEntry, port: Int, waitForHealth: Bool) {
        assertMain()
        // A new load supersedes any stop that is still awaiting its
        // follow-up unload.
        omlxPendingUnload.remove(model.id)
        let epoch = (omlxLoadEpoch[model.id] ?? 0) + 1
        omlxLoadEpoch[model.id] = epoch
        let modelId = omlxModelId(for: model)
        let leaf = model.path.lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if waitForHealth {
                var tries = 0
                while tries < 60, !self.omlxHealthy(port: port) {
                    Thread.sleep(forTimeInterval: 1.0)
                    tries += 1
                }
            }
            // Store-relative id first, folder-name fallback. An unknown
            // id 404s immediately, so the fallback costs nothing when the
            // first id is right.
            let ok = self.postOmlx("load", modelId: modelId, port: port, timeout: 300)
                || self.postOmlx("load", modelId: leaf, port: port, timeout: 300)
            let pid = ok ? self.omlxServerPid() : nil
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard self.omlxLoadEpoch[model.id] == epoch else {
                    // Superseded — a stop, or a newer load. If the user
                    // stopped while this load was in flight, the model
                    // can still land resident server-side; honour the
                    // stop with ONE follow-up unload.
                    if ok, self.omlxPendingUnload.remove(model.id) != nil {
                        let mId = modelId, leafId = leaf
                        DispatchQueue.global(qos: .utility).async { [weak self] in
                            guard let self = self else { return }
                            _ = self.postOmlx("unload", modelId: mId, port: port, timeout: 60)
                                || self.postOmlx("unload", modelId: leafId, port: port, timeout: 60)
                        }
                    }
                    return
                }
                var s = self.modelStates[model.id] ?? ModelState()
                if ok {
                    s.isRunning = true
                    s.pid = pid
                    s.port = port
                    s.ctxSize = 0
                    s.lastError = nil
                    // A running model is checked in the menu (same rule
                    // the generic spawn path applies).
                    self.selected.insert(model.id)
                } else {
                    s.isRunning = false
                    s.pid = nil
                    s.lastError = "oMLX on 127.0.0.1:\(port) refused to load \(modelId)"
                }
                self.modelStates[model.id] = s
                // Re-read reality right away so the row settles now
                // rather than on the next 3s tick.
                self.syncQueue.async { [weak self] in
                    self?.syncWithRunningProcesses()
                }
            }
        }
    }

    // MARK: - mlx-serve backend (ddalcu)

    /// Resolved mlx-serve model root (settings override, else the shared
    /// `~/.mlx-serve/models` store).
    func resolvedMlxServeModelDir() -> String {
        if !settings.mlxServeModelDir.isEmpty { return settings.mlxServeModelDir }
        return NSHomeDirectory() + "/.mlx-serve/models"
    }

    /// Resolved mlx-serve binary (settings override, else staged install,
    /// else Homebrew, else PATH).
    func resolvedMlxServeServerPath() -> String {
        if !settings.mlxServeServerPath.isEmpty { return settings.mlxServeServerPath }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("AI/tools/mlx-serve/current/mlx-serve").path,
            "/opt/homebrew/bin/mlx-serve",
            "/usr/local/bin/mlx-serve",
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return c
        }
        return "mlx-serve"   // last resort: PATH lookup
    }

    // MARK: - sushi backend (beamivalice/sushi — the mlx-serve fork)

    /// Resolved sushi model root (settings override, else the shared
    /// `~/.sushi/models` store).
    func resolvedSushiModelDir() -> String {
        if !settings.sushiModelDir.isEmpty { return settings.sushiModelDir }
        return NSHomeDirectory() + "/.sushi/models"
    }

    /// Resolved sushi binary (settings override, else Homebrew, else
    /// ~/.local/bin, else PATH).
    func resolvedSushiServerPath() -> String {
        if !settings.sushiServerPath.isEmpty { return settings.sushiServerPath }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            "/opt/homebrew/bin/sushi",
            home.appendingPathComponent(".local/bin/sushi").path,
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return c
        }
        return "sushi"   // last resort: PATH lookup
    }

    /// Walk the sushi store (folder nesting, max depth 2) and collect
    /// directories that look like models (config.json + *.safetensors).
    /// ONE shared server serves them all on sushiPort; models load on
    /// demand and unload one at a time via POST /v1/unload-model.
    private func sushiEntries(at dir: URL, depth: Int, into entries: inout [ModelEntry]) {
        guard depth < 2 else { return }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in contents {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { continue }
            let names = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).map { $0.lowercased() }
            let isModel = names.contains("config.json")
                && names.contains(where: { $0.hasSuffix(".safetensors") })
            if isModel {
                entries.append(ModelEntry(
                    id: url.path,
                    name: url.lastPathComponent,
                    path: url,
                    backend: .sushi
                ))
            } else {
                sushiEntries(at: url, depth: depth + 1, into: &entries)
            }
        }
    }

    /// Is a sushi server currently healthy on the configured port?
    private func sushiServerHealthy() -> Bool {
        let port = settings.sushiPort > 0 ? settings.sushiPort : 12345
        return sushiHealthy(port: port)
    }

    /// Health probe against an EXPLICIT port. Background callers use this —
    /// `settings` is main-owned and must not be read off the main thread.
    private func sushiHealthy(port: Int) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) { ok = true }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 3.0)
        return ok
    }

    /// Store-relative model id the sushi API expects (`/v1/models`,
    /// `/v1/load-model`, `/v1/unload-model`): the path under the store
    /// root. The folder name is the documented fallback.
    private func sushiModelId(for model: ModelEntry) -> String {
        let root = resolvedSushiModelDir()
        var rel = model.path.path
        if rel.hasPrefix(root + "/") { rel = String(rel.dropFirst(root.count + 1)) }
        return rel
    }

    /// Model ids currently RESIDENT on a sushi server (GET /v1/models,
    /// `loaded == true`). The store serves every model from ONE process
    /// and loads them lazily, so "the server is up" says NOTHING about a
    /// given model — residency is the truth. Returns nil when the probe
    /// itself failed, so callers never treat "unknown" as "gone".
    private func sushiLoadedModelIds(port: Int) -> Set<String>? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        let sem = DispatchSemaphore(value: 0)
        var ids: Set<String>? = nil
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = obj["data"] as? [[String: Any]] else { return }
            var loaded = Set<String>()
            for m in arr where (m["loaded"] as? Bool) == true {
                if let id = m["id"] as? String { loaded.insert(id) }
            }
            ids = loaded
        }.resume()
        _ = sem.wait(timeout: .now() + 3.0)
        return ids
    }

    /// POST `/v1/load-model` / `/v1/unload-model` to the shared sushi
    /// server. The server is SYNCHRONOUS for load-model — it answers only
    /// once the model is resident — so the timeout must cover a real
    /// model load (49 GB pack: ~40-55 s).
    private func postSushi(_ endpoint: String, modelId: String, port: Int,
                           timeout: TimeInterval) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/\(endpoint)") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["model": modelId])
        req.timeoutInterval = timeout
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) { ok = true }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 1.0)
        return ok
    }

    /// Make `model` resident on the shared sushi server WITHOUT blocking
    /// the UI (mirror of `beginMlxServeLoad`; server-side the call answers
    /// only once resident, ~40-55 s for the 49 GB Qwen3.8 pack). A
    /// preflight refusal surfaces as a fast 503 — no long wait there.
    private func beginSushiLoad(_ model: ModelEntry, port: Int, waitForHealth: Bool) {
        assertMain()
        sushiPendingUnload.remove(model.id)
        let epoch = (sushiLoadEpoch[model.id] ?? 0) + 1
        sushiLoadEpoch[model.id] = epoch
        let modelId = sushiModelId(for: model)
        let leaf = model.path.lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if waitForHealth {
                var tries = 0
                while tries < 30, !self.sushiHealthy(port: port) {
                    Thread.sleep(forTimeInterval: 1.0)
                    tries += 1
                }
            }
            let ok = self.postSushi("load-model", modelId: modelId, port: port, timeout: 300)
                || self.postSushi("load-model", modelId: leaf, port: port, timeout: 300)
            let pid = ok ? self.sushiServerPid() : nil
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard self.sushiLoadEpoch[model.id] == epoch else {
                    // Superseded — honour a stop that arrived mid-load with
                    // ONE follow-up unload if the load still landed.
                    if ok, self.sushiPendingUnload.remove(model.id) != nil {
                        let mId = modelId, leafId = leaf
                        DispatchQueue.global(qos: .utility).async { [weak self] in
                            guard let self = self else { return }
                            _ = self.postSushi("unload-model", modelId: mId, port: port, timeout: 30)
                                || self.postSushi("unload-model", modelId: leafId, port: port, timeout: 30)
                        }
                    }
                    return
                }
                var s = self.modelStates[model.id] ?? ModelState()
                if ok {
                    s.isRunning = true
                    s.pid = pid
                    s.port = port
                    s.ctxSize = 0
                    s.lastError = nil
                    self.selected.insert(model.id)
                } else {
                    s.isRunning = false
                    s.pid = nil
                    s.lastError = "sushi on 127.0.0.1:\(port) refused to load \(modelId)"
                }
                self.modelStates[model.id] = s
                self.syncQueue.async { [weak self] in
                    self?.syncWithRunningProcesses()
                }
            }
        }
    }

    /// PID of a running sushi server process, if any.
    private func sushiServerPid() -> Int32? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "pgrep -f 'sushi serve' | head -1"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Int32(s)
        } catch { return nil }
    }

    // MARK: - Strata backend (Niko1221/Strata — own Metal engine, one config per model)

    /// Root of the Strata checkout (settings override, else
    /// `~/Projects/Strata`). Holds `.venv/bin/python`, `serve/server.py`,
    /// `build-metal/strata` and the `strata-<model>.json` run configs.
    func resolvedStrataEngineDir() -> String {
        if !settings.strataEngineDir.isEmpty { return settings.strataEngineDir }
        return NSHomeDirectory() + "/Projects/Strata"
    }

    /// Directory scanned for run configs (`strata-*.json`). Empty setting
    /// means the engine root, where `setup.sh` writes them.
    func resolvedStrataConfigDir() -> String {
        if !settings.strataConfigDir.isEmpty { return settings.strataConfigDir }
        return resolvedStrataEngineDir()
    }

    /// The venv Python that runs the server (Strata keeps its own venv; the
    /// system Python 3.9 cannot run it).
    func resolvedStrataPython() -> String {
        resolvedStrataEngineDir() + "/.venv/bin/python"
    }

    /// `serve/server.py` inside the checkout.
    func resolvedStrataServerPy() -> String {
        resolvedStrataEngineDir() + "/serve/server.py"
    }

    /// Walk the config directory for `strata-*.json` run configs. Each one
    /// is a model: the config names the pack, the engine binary and the
    /// decode flags (`--spec`, `--mtp`, `--max-context`, ...). The config's
    /// own `model_name` is the label the server answers to.
    private func strataEntries(at dir: URL, into entries: inout [ModelEntry]) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in contents {
            guard url.pathExtension.lowercased() == "json",
                  url.lastPathComponent.hasPrefix("strata-") else { continue }
            var name = url.deletingPathExtension().lastPathComponent
            if let data = try? Data(contentsOf: url),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let mn = obj["model_name"] as? String, !mn.isEmpty {
                name = mn
            }
            entries.append(ModelEntry(id: url.path, name: name, path: url, backend: .strata))
        }
    }

    /// Server state on a Strata port. The engine keeps answering
    /// `/v1/models` while the model is unloaded (`auto_load` reloads it on
    /// the next request), so "up" and "model resident" are different
    /// questions — return both.
    private func strataStatus(port: Int) -> (up: Bool, loaded: Bool) {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return (false, false) }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        let sem = DispatchSemaphore(value: 0)
        var up = false
        var loaded = false
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
            up = true
            if let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let arr = obj["data"] as? [[String: Any]],
               let first = arr.first,
               let status = first["status"] as? [String: Any] {
                loaded = (status["value"] as? String) == "loaded"
            }
        }.resume()
        _ = sem.wait(timeout: .now() + 3.0)
        return (up, loaded)
    }

    /// POST `/v1/load` or `/v1/unload`. Strata names the endpoints WITHOUT
    /// the `-model` suffix sushi/mlx-serve use. Load is synchronous
    /// (answers once resident); unload frees the model and keeps the
    /// server process up.
    private func postStrata(_ endpoint: String, modelId: String, port: Int,
                            timeout: TimeInterval) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/\(endpoint)") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["model": modelId])
        req.timeoutInterval = timeout
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) { ok = true }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 1.0)
        return ok
    }

    /// PID of the Strata server started from a given run config (one
    /// server per config, so the config path in argv identifies it).
    private func strataServerPid(configPath: String) -> Int32? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "pgrep -f 'serve/server.py.*--config \(configPath)' | head -1"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Int32(s)
        } catch { return nil }
    }

    /// Make a model resident on an ALREADY RUNNING Strata server without
    /// blocking the UI (same shape as `beginSushiLoad`: the POST answers
    /// only once the model is loaded, ~4 s warm / ~40 s cold).
    private func beginStrataLoad(_ model: ModelEntry, port: Int) {
        assertMain()
        strataPendingUnload.remove(model.id)
        let epoch = (strataLoadEpoch[model.id] ?? 0) + 1
        strataLoadEpoch[model.id] = epoch
        let modelId = model.name
        let cfg = model.path.path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let ok = self.postStrata("load", modelId: modelId, port: port, timeout: 300)
            let pid = ok ? self.strataServerPid(configPath: cfg) : nil
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard self.strataLoadEpoch[model.id] == epoch else {
                    if ok, self.strataPendingUnload.remove(model.id) != nil {
                        DispatchQueue.global(qos: .utility).async { [weak self] in
                            _ = self?.postStrata("unload", modelId: modelId, port: port, timeout: 30)
                        }
                    }
                    return
                }
                var s = self.modelStates[model.id] ?? ModelState()
                if ok {
                    s.isRunning = true
                    s.pid = pid
                    s.port = port
                    s.lastError = nil
                    self.selected.insert(model.id)
                } else {
                    s.isRunning = false
                    s.pid = nil
                    s.lastError = "Strata on 127.0.0.1:\(port) refused to load \(modelId)"
                }
                self.modelStates[model.id] = s
                self.syncQueue.async { [weak self] in
                    self?.syncWithRunningProcesses()
                }
            }
        }
    }

    /// Walk the mlx-serve store (org/model nesting, max depth 2) and collect
    /// directories that look like models (config.json + *.safetensors).
    /// Unlike MLX entries these all share ONE server process on
    /// mlxServePort; models load on demand by name and unload one at a
    /// time via POST /v1/unload-model.
    private func mlxServeEntries(at dir: URL, depth: Int, into entries: inout [ModelEntry]) {
        guard depth < 2 else { return }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in contents {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { continue }
            let names = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).map { $0.lowercased() }
            // A store model is either a plain MLX dir (config.json +
            // root-level *.safetensors) or a diffusers-style pipeline
            // whose weights live in component subdirs and which is marked
            // by model_index.json (e.g. the Qwen-Image image models).
            let isPlainMLX = names.contains("config.json")
                && names.contains(where: { $0.hasSuffix(".safetensors") })
            let isPipeline = names.contains("model_index.json")
            if isPlainMLX || isPipeline {
                entries.append(ModelEntry(
                    id: url.path,
                    name: url.lastPathComponent,
                    path: url,
                    backend: .mlxserve
                ))
            } else {
                mlxServeEntries(at: url, depth: depth + 1, into: &entries)
            }
        }
    }

    // MARK: - Splash backend (paperniuk/splash M1/M2 fork)

    /// Resolved Splash model root (settings override, else the engine's
    /// own install root: ~/Library/Application Support/Splash/models).
    func resolvedSplashModelDir() -> String {
        if !settings.splashModelDir.isEmpty { return settings.splashModelDir }
        return NSHomeDirectory() + "/Library/Application Support/Splash/models"
    }

    /// Resolved `splash-m1` launcher (settings override, else the
    /// installer's Homebrew shim, else PATH).
    func resolvedSplashPath() -> String {
        if !settings.splashServerPath.isEmpty { return settings.splashServerPath }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            "/opt/homebrew/bin/splash-m1",
            home.appendingPathComponent(".local/bin/splash-m1").path,
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return c
        }
        return "splash-m1"   // last resort: PATH lookup
    }

    /// `owner/repo` id the Splash launcher expects for a model dir — its
    /// `--model` flag takes a full Hugging Face repo id and REJECTS local
    /// paths. The dir layout under the Splash root IS `<org>/<repo>`.
    private func splashModelRepoId(for model: ModelEntry) -> String {
        let root = resolvedSplashModelDir()
        if model.path.path.hasPrefix(root + "/") {
            return String(model.path.path.dropFirst(root.count + 1))
        }
        return model.path.lastPathComponent
    }

    /// Walk the Splash root (org/model nesting, max depth 2) and collect
    /// package directories. A Splash package is the engine's own layout:
    /// `manifest.json` + `target/` (layer bins), `draft/` (DFlash2 spec-
    /// decode drafter), `tokenizer/`, optionally `vision/`. NOTE: the
    /// installed `<org>/<repo>` entries are SYMLINKS into the shared HF
    /// cache — they must NOT be skipped (the engine's argv carries this
    /// exact symlink path, so the id must too). Deeper symlinks are not
    /// followed unless they are packages.
    private func splashEntries(at dir: URL, depth: Int, into entries: inout [ModelEntry]) {
        guard depth < 2 else { return }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in contents {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
            let names = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).map { $0.lowercased() }
            // 1.0.x engine packages carry `manifest.json`; 1.3.x resolves upstream
            // MLX/GGUF models into `.resolved/<sha>` dirs described by `model.json`.
            // Both layouts serve from `<org>/<repo>` and expose `target/` + `draft/`.
            if (names.contains("manifest.json") || names.contains("model.json")),
               names.contains("target") {
                entries.append(ModelEntry(
                    id: url.path,
                    name: url.lastPathComponent,
                    path: url,
                    backend: .splash
                ))
            } else if !isLink {
                splashEntries(at: url, depth: depth + 1, into: &entries)
            }
        }
    }

    /// Is a mlx-serve server currently healthy on the configured port?
    private func mlxServeServerHealthy() -> Bool {
        let port = settings.mlxServePort > 0 ? settings.mlxServePort : 11234
        return mlxServeHealthy(port: port)
    }

    /// Health probe against an EXPLICIT port. Background callers use this —
    /// `settings` is main-owned and must not be read off the main thread.
    private func mlxServeHealthy(port: Int) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) { ok = true }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 3.0)
        return ok
    }

    /// Store-relative model id the mlx-serve API expects (`/v1/models`,
    /// `/v1/load-model`, `/v1/unload-model`): the path under the store
    /// root (`org/model`). The folder name is the documented fallback.
    private func mlxServeModelId(for model: ModelEntry) -> String {
        let root = resolvedMlxServeModelDir()
        var rel = model.path.path
        if rel.hasPrefix(root + "/") { rel = String(rel.dropFirst(root.count + 1)) }
        return rel
    }

    /// Model ids currently RESIDENT on a mlx-serve server (GET /v1/models,
    /// `loaded == true`). The store serves every model from ONE always-on
    /// process and loads them lazily, so "the server is up" says NOTHING
    /// about a given model — residency is the truth (2026-09-16: a stop in
    /// the menu used to flip back to running within one 3s tick because the
    /// shared server keeps serving *availability*). Returns nil when the
    /// probe itself failed, so callers never treat "unknown" as "gone".
    private func mlxServeLoadedModelIds(port: Int) -> Set<String>? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        let sem = DispatchSemaphore(value: 0)
        var ids: Set<String>? = nil
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = obj["data"] as? [[String: Any]] else { return }
            var loaded = Set<String>()
            for m in arr where (m["loaded"] as? Bool) == true {
                if let id = m["id"] as? String { loaded.insert(id) }
            }
            ids = loaded
        }.resume()
        _ = sem.wait(timeout: .now() + 3.0)
        return ids
    }

    /// POST `/v1/load-model` / `/v1/unload-model` to the shared server.
    /// The server is SYNCHRONOUS for load-model — it answers only once the
    /// model is resident — so the timeout must cover a real model load
    /// (a 27B takes tens of seconds).
    private func postMlxServe(_ endpoint: String, modelId: String, port: Int,
                              timeout: TimeInterval) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/\(endpoint)") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["model": modelId])
        req.timeoutInterval = timeout
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) { ok = true }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 1.0)
        return ok
    }

    /// Make `model` resident on the shared mlx-serve server WITHOUT blocking
    /// the UI. The server answers `/v1/load-model` only once the model is
    /// loaded, so this runs on a background queue and applies the result on
    /// main: success marks the row running (pid/port taken from the shared
    /// process), failure records `lastError` so the row explains itself.
    /// `waitForHealth` polls `/health` first — used right after spawning the
    /// server, when it is not answering yet.
    private func beginMlxServeLoad(_ model: ModelEntry, port: Int, waitForHealth: Bool) {
        assertMain()
        // A new load supersedes any stop that is still awaiting its
        // follow-up unload.
        mlxServePendingUnload.remove(model.id)
        let epoch = (mlxServeLoadEpoch[model.id] ?? 0) + 1
        mlxServeLoadEpoch[model.id] = epoch
        let modelId = mlxServeModelId(for: model)
        let leaf = model.path.lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if waitForHealth {
                var tries = 0
                while tries < 30, !self.mlxServeHealthy(port: port) {
                    Thread.sleep(forTimeInterval: 1.0)
                    tries += 1
                }
            }
            // Server-side ids are the store-relative path; the folder name
            // is the documented fallback. An unknown id 404s immediately,
            // so the fallback costs nothing when the first id is right.
            let ok = self.postMlxServe("load-model", modelId: modelId, port: port, timeout: 300)
                || self.postMlxServe("load-model", modelId: leaf, port: port, timeout: 300)
            let pid = ok ? self.mlxServeServerPid() : nil
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard self.mlxServeLoadEpoch[model.id] == epoch else {
                    // Superseded — a stop, or a newer load. If the user
                    // stopped while this load was in flight, the model can
                    // still land resident server-side; honour the stop with
                    // ONE follow-up unload.
                    if ok, self.mlxServePendingUnload.remove(model.id) != nil {
                        let mId = modelId, leafId = leaf
                        DispatchQueue.global(qos: .utility).async { [weak self] in
                            guard let self = self else { return }
                            _ = self.postMlxServe("unload-model", modelId: mId, port: port, timeout: 30)
                                || self.postMlxServe("unload-model", modelId: leafId, port: port, timeout: 30)
                        }
                    }
                    return
                }
                var s = self.modelStates[model.id] ?? ModelState()
                if ok {
                    s.isRunning = true
                    s.pid = pid
                    s.port = port
                    s.ctxSize = 0
                    s.lastError = nil
                    // A running model is checked in the menu (same rule the
                    // generic spawn path applies).
                    self.selected.insert(model.id)
                } else {
                    s.isRunning = false
                    s.pid = nil
                    s.lastError = "mlx-serve on 127.0.0.1:\(port) refused to load \(modelId)"
                }
                self.modelStates[model.id] = s
                // Re-read reality right away so the row settles now rather
                // than on the next 3s tick.
                self.syncQueue.async { [weak self] in
                    self?.syncWithRunningProcesses()
                }
            }
        }
    }

    /// PID of a running mlx-serve server process, if any. The argv carries
    /// the binary path plus `serve` (e.g. `.../mlx-serve serve --host ...`).
    private func mlxServeServerPid() -> Int32? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "pgrep -f 'mlx-serve serve' | head -1"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Int32(s)
        } catch { return nil }
    }

    // MARK: - Load / Unload
    // ----------------------------------------------------------------------------
    //  `loadModel` spawns a new `llama-server` or `mlx_lm.server` process
    //  for a model. `unloadModel` terminates it. `unloadAll` cleans up
    //  everything. All three methods are safe to call from the UI thread.

    /// Start a server for the given model. No-op if it's already running.
    func loadModel(_ model: ModelEntry) {
        assertMain()   // A3: all state mutation must happen on main


        // Don't start a second instance of the same model.
        if let s = modelStates[model.id], s.isRunning { return }

        // Pick a port: prefer the per-model saved port (only when override
        // is enabled); otherwise the first available port from defaultPort.
        let overrides = perModelOverrideEnabled(for: model)
        let preferredPort = overrides ? perModelPort(for: model) : 0
        let port = preferredPort > 0 ? preferredPort : nextAvailablePort()
        // The port the server will ACTUALLY bind. oMLX and MTPLX ignore
        // the generic `port` above (each uses its own fixed port), so
        // track the real value in `statePort` for menu display + the
        // Copy endpoint. Regression note (2026-09-10): MTPLX spawned on
        // mtplxPort=8085 but state kept 8080 — the menu showed a port
        // nobody was listening on.
        var statePort = port
        let ctx = overrides ? perModelCtxSize(for: model) : settings.defaultCtxSize

        // Helper: get a setting value — per-model override if enabled + exists,
        // otherwise global.
        func pm<T>(_ key: String, global globalVal: T, for model: ModelEntry) -> T {
            if overrides && perModelSettingExists(key, for: model) {
                return perModelSetting(key, default: globalVal, for: model)
            }
            return globalVal
        }

        // Resolve effective settings for this model load.
        let effTemp = pm("temperature", global: settings.temperature, for: model)
        let effTopP = pm("topP", global: settings.topP, for: model)
        let effTopK = pm("topK", global: settings.topK, for: model)
        let effRepeatPenalty = pm("repeatPenalty", global: settings.repeatPenalty, for: model)
        let effKvK = pm("kvCacheTypeK", global: settings.kvCacheTypeK, for: model)
        let effKvV = pm("kvCacheTypeV", global: settings.kvCacheTypeV, for: model)
        let effThinking = pm("thinkingEnabled", global: settings.thinkingEnabled, for: model)
        let effMtp = pm("enableMtp", global: settings.enableMtp, for: model)
        let effDflash = pm("enableDflash", global: settings.enableDflash, for: model)
        let effExtraArgs = pm("extraArgs", global: settings.globalExtraArgs, for: model)

        // Build the command line.
        let task = Process()
        var args: [String] = []
        var executable: String

        switch model.backend {
        case .gguf:
            // GGUF: invoke llama-server with -m <model>.
            executable = settings.llamaServerPath
            args += ["-m", model.path.path]
            // Auto-attach a matching mmproj projection model if present.
            // This enables vision models (e.g. gemma-3) without manual
            // configuration.
            if let mmproj = findMmproj(for: model.path) {
                args += ["--mmproj", mmproj.path]
            }
            // MTP: some models ship MTP built into the GGUF (infix -mtp- in name),
            // while others carry a separate mtp-*.gguf companion. If a companion
            // exists, pass --spec-draft-model explicitly.

            // Apply chat template override if configured in settings.
            // Agentic harnesses (opencode, pi) need custom templates to fix
            // tool-calling edge cases (broken arg formatting, dropped reasoning,
            // disabled thinking, null corruption).
            if !settings.chatTemplatePath.isEmpty &&
               FileManager.default.fileExists(atPath: settings.chatTemplatePath) {
                args += ["--chat-template", settings.chatTemplatePath]
            }
            // All GPU layers on Metal — on Apple Silicon, Metal compute
            // is significantly faster than CPU fallback for all transformer
            // layers. Unified memory means no VRAM/RAM split.
            args += ["-ngl", "99"]

            // Context size (only set if explicitly configured).
            if ctx > 0 {
                args += ["--ctx-size", "\(ctx)"]
            }
            // KV cache quantization — critical for Mac memory management.
            // q8_0 K + q4_0 V halves KV memory with minimal quality loss.
            args += ["--cache-type-k", effKvK,
                     "--cache-type-v", effKvV]

            // Flash attention — reduces KV memory and speeds up long context.
            if settings.flashAttention {
                args += ["-fa", "on"]
            }

            // Slots endpoint (local-only) — lets the TTL auto-unload poll
            // detect activity. Harmless when TTL is off.
            args += ["--slots"]

            // Reasoning suppression — Gemma 4 emits reasoning_content that
            // breaks OpenAI-compatible clients (opencode, pi, OpenClaw).
            // See docs/GEMMA4_LOADING_DETAILS.md §3.2.
            if pm("suppressReasoning", global: settings.suppressReasoning, for: model) {
                args += ["--reasoning", "off", "--reasoning-format", "none"]
            }

            // Thinking mode — when enabled, model generates reasoning tokens
            // before responding. Better for coding/tools, worse for latency.
            if !effThinking {
                args += ["--chat-template-kwargs", "{\"enable_thinking\":false}"]
            }

            // MTP (Multi-Token Prediction): ON by default. Check if the model
            // actually supports MTP (companion mtp-*.gguf or built-in via
            // filename infix -MTP-). If not, silently skip — no-op.
            var specTypeAttached = false
            if effMtp {
                // Detect MTP support: companion file or built-in infix
                let hasCompanion = findMtpDraftModel(for: model.path) != nil
                let nameContainsMtp = model.name.range(of: "-MTP-", options: .caseInsensitive) != nil
                if hasCompanion || nameContainsMtp {
                    specTypeAttached = true
                    args += ["--spec-type", "draft-mtp"]
                    if let draft = findMtpDraftModel(for: model.path) {
                        args += ["--spec-draft-model", draft.path]
                    }
                }
            }

            // DFlash (block-diffusion speculative decoding): ON by default.
            // Muse Glimmer ships dflash-kquant.gguf as a companion drafter.
            // Attach --spec-type draft-dflash when one exists and no MTP
            // head was attached (the two speculative methods are exclusive).
            var dflashAttached = false
            if effDflash && !specTypeAttached,
               let draft = findDflashDraftModel(for: model.path) {
                dflashAttached = true
                args += ["--spec-type", "draft-dflash"]
                args += ["--spec-draft-model", draft.path]
                args += ["--spec-draft-n-max", "15"]
                // Adaptive disengage: when greedy acceptance drops below
                // 0.4 (Muse's reasoning phase on open-ended prompts), the
                // drafter stops proposing — measured net loss (7.5 t/s)
                // vs baseline (10 t/s) without this. Structured/agentic
                // prompts keep 60-75% acceptance and full speed.
                args += ["--spec-draft-p-min", "0.4"]
            }

            // Sampling defaults — shared with MLX.
            args += ["--temp", "\(effTemp)"]
            // top-p/top-k/repeat-penalty skew the distribution the DFlash
            // drafter verifies against, collapsing block acceptance
            // (measured on Muse Glimmer: 63% -> 13%, 25 t/s -> 7 t/s).
            // Omit them while a DFlash drafter is attached; temperature
            // stays user-controlled.
            if !dflashAttached {
                args += ["--top-p", "\(effTopP)",
                         "--top-k", "\(effTopK)",
                         "--repeat-penalty", "\(effRepeatPenalty)"]
            }
            if settings.seed > 0 {
                args += ["--seed", "\(settings.seed)"]
            }

            // Performance (llama-server only).
            if settings.cpuThreads > 0 {
                args += ["-t", "\(settings.cpuThreads)"]
            }
            args += ["-b", "\(settings.batchSize)"]
            if settings.mlock {
                args += ["--mlock"]
            }
            if settings.noMmap {
                args += ["--no-mmap"]
            }
        case .mlxvlm:
            // MLX VLM: served by mlx_vlm.server. Its CLI takes --model,
            // --host/--port, --max-kv-size and --trust-remote-code but NO
            // sampler flags (--temp/--top-p/--top-k/--seed do not exist),
            // so passing them would abort the launch. Sampling for VLMs is
            // decided by the caller per request.
            executable = resolvedMlxVlmServerPath()
            args += ["--model", model.path.path, "--trust-remote-code"]
            if settings.mlxMaxKvSize > 0 {
                args += ["--max-kv-size", "\(settings.mlxMaxKvSize)"]
            }
        case .mlx:
            // MLX: invoke mlx_lm.server with --model <dir>.
            executable = settings.mlxServerPath
            args += ["--model", model.path.path]

            // Sampling defaults — shared with llama-server.
            args += ["--temp", "\(effTemp)",
                     "--top-p", "\(effTopP)",
                     "--top-k", "\(effTopK)"]
            if settings.seed > 0 {
                args += ["--seed", "\(settings.seed)"]
            }
            // Max KV size — caps memory for MLX on constrained Macs.
            if settings.mlxMaxKvSize > 0 {
                args += ["--max-kv-size", "\(settings.mlxMaxKvSize)"]
            }
        case .omlx:
            // oMLX: ONE server process serves every model under the oMLX
            // model root on settings.omlxPort. Loading an entry means
            // ensure the shared server is up (adopt a running one or
            // spawn it) AND make THIS model resident: the root loads
            // models from disk lazily, so a healthy server alone only
            // means "available on demand", not "loaded". Before
            // 2026-10-09 the app treated the server as "every oMLX model
            // loaded" — loading one row painted every sibling as loaded
            // and nothing was actually loaded. Sampling/MTP/VLM config is
            // handled by oMLX itself (~/.omlx/model_settings.json). The
            // load runs off the main thread and the row flips to running
            // only once the model is really resident; an
            // optimistically-set row would be cleared by the 3s
            // residency sync and the menu spinner would never settle.
            executable = resolvedOmlxServerPath()
            let omlxPort = settings.omlxPort > 0 ? settings.omlxPort : 8000
            if omlxServerHealthy() {
                beginOmlxLoad(model, port: omlxPort, waitForHealth: false)
                return
            }
            let root = resolvedOmlxModelDir()
            args += ["serve", "--model-dir", root]
            statePort = omlxPort
            if settings.omlxPort > 0 {
                args += ["--port", "\(settings.omlxPort)"]
            }
            // NOTE: no --host — oMLX binds 127.0.0.1 by default.
            beginOmlxLoad(model, port: omlxPort, waitForHealth: true)
        case .mtplx:
            // MTPLX: serve one model with native MTP speculative decoding.
            executable = resolvedMtplxPath()
            args += ["serve", "--model", model.path.path]
            let mtpPort = perModelPort(for: model)
            let resolvedMtpPort = mtpPort != 0 ? mtpPort : settings.mtplxPort
            args += ["--port", "\(resolvedMtpPort)"]
            statePort = resolvedMtpPort
            args += ["--depth", "\(settings.mtplxDepth)"]
            args += ["--profile", settings.mtplxProfile]
            args += ["--no-auth"]
            // NOTE: mtplx binds 127.0.0.1 by default.
        case .ds4:
            // DS4 (DwarfStar): one server per model, curated GGUFs.
            // Qwen3.8-Flash-Next models REQUIRE the external PLE n-gram
            // sidecar (--ple) or the load fails.
            executable = resolvedDs4ServerPath()
            args += ["-m", model.path.path]
            if let ple = findPleSidecar(for: model.path) {
                args += ["--ple", ple.path]
            }
            // The engine compiles its Metal kernels from `metal/*.metal`
            // relative to the working directory — point it at the engine
            // checkout regardless of how we were launched (menu bar, MCP,
            // CLI all spawn from different CWDs).
            let ds4EngineDir = (executable as NSString).deletingLastPathComponent
            if !ds4EngineDir.isEmpty {
                args += ["--chdir", ds4EngineDir]
            }
            let ds4PreferredPort = perModelPort(for: model)
            let resolvedDs4Port = ds4PreferredPort != 0 ? ds4PreferredPort : settings.ds4Port
            args += ["--port", "\(resolvedDs4Port)"]
            statePort = resolvedDs4Port
            // Daily settings measured for a 64 GB Mac (M2 Max, 2026-09-11):
            // 1024-token prefill chunks are throughput-neutral and the
            // lowest-memory choice; context comes from the global /
            // per-model ctx setting (64K is the docs' daily context).
            args += ["--metal", "--prefill-chunk", "1024"]
            // --cors adds Access-Control-Allow-* headers so local browser
            // chat pages (file:// or other origins) can call the API.
            args += ["--cors"]
            if ctx > 0 {
                args += ["--ctx", "\(ctx)"]
            }
            // MTP speculation: measured +22% decode (26.6 vs 21.7 t/s at
            // 64K, 81% draft acceptance). --mtp-exact-sampling keeps the
            // ordinary sampling distribution under speculation.
            if effMtp {
                args += ["--mtp", "--mtp-exact-sampling"]
            }
            // NOTE: ds4-server binds 127.0.0.1 by default.
        case .mlxserve:
            // mlx-serve (ddalcu): ONE shared server serves every model in
            // its store on settings.mlxServePort. Loading an entry means
            // ensure the server is up (adopt a running one — e.g. the
            // LaunchAgent's — or spawn it) AND make THIS model resident:
            // the store loads models from disk lazily, so a healthy server
            // alone only means "available on demand", not "loaded".
            // The load runs off the main thread (server-side it is
            // synchronous — it can take tens of seconds for a large model)
            // and the row flips to running only once the model is really
            // resident; an optimistically-set row would be cleared by the
            // 3s residency sync and the menu spinner would never settle.
            executable = resolvedMlxServeServerPath()
            let msPort = settings.mlxServePort > 0 ? settings.mlxServePort : 11234
            if mlxServeServerHealthy() {
                beginMlxServeLoad(model, port: msPort, waitForHealth: false)
                return
            }
            let msRoot = resolvedMlxServeModelDir()
            args += ["serve", "--host", "127.0.0.1", "--model-dir", msRoot]
            statePort = msPort
            args += ["--port", "\(statePort)"]
            beginMlxServeLoad(model, port: msPort, waitForHealth: true)
        case .splash:
            // Splash (paperniuk/splash M1/M2 fork): one server per model
            // (like MTPLX). `--model` must be the FULL Hugging Face repo
            // id (owner/repo) — the launcher rejects local paths and
            // serves the package from its own install root. It verifies
            // the package against manifest.json at startup (warm launch
            // ~20 s; first launch ~40 s). Binds 127.0.0.1 by default.
            executable = resolvedSplashPath()
            args += ["serve", "--model", splashModelRepoId(for: model)]
            let splashPreferredPort = perModelPort(for: model)
            let resolvedSplashPort = splashPreferredPort != 0 ? splashPreferredPort : settings.splashPort
            args += ["--port", "\(resolvedSplashPort)"]
            statePort = resolvedSplashPort
        case .sushi:
            // sushi (beamivalice/sushi — the mlx-serve fork): ONE shared
            // server serves every model in its store on settings.sushiPort.
            // Loading an entry means ensure the server is up (adopt a
            // running one or spawn it) AND make THIS model resident
            // (POST /v1/load-model — synchronous, ~40-55 s for the 49 GB
            // Qwen3.8 pack; the row flips to running only once really
            // resident). Spawn flags are the Sirius-validated 64 GB recipe
            // (2026-09-29): an explicit --ctx-size switches the load to
            // the context-billed requirement (the flat auto-context bill
            // of ~56 GiB refuses on this box) and --max-resident-mem 0
            // disables the free-RAM-derived registry cap (observed
            // 46.09 GB) that otherwise refuses the 49 GB load.
            executable = resolvedSushiServerPath()
            let sushiPort = settings.sushiPort > 0 ? settings.sushiPort : 12345
            if sushiServerHealthy() {
                beginSushiLoad(model, port: sushiPort, waitForHealth: false)
                return
            }
            let sushiRoot = resolvedSushiModelDir()
            args += ["serve", "--host", "127.0.0.1", "--model-dir", sushiRoot]
            statePort = sushiPort
            args += ["--port", "\(statePort)"]
            args += ["--ctx-size", "131072", "--max-resident-mem", "0"]
            // Keep a persistent log next to the store so diagnostics
            // survive the /dev/null redirect below.
            let sushiLogDir = NSHomeDirectory() + "/.sushi/logs"
            try? FileManager.default.createDirectory(
                atPath: sushiLogDir, withIntermediateDirectories: true)
            args += ["--log-file", sushiLogDir + "/serve.log"]
            beginSushiLoad(model, port: sushiPort, waitForHealth: true)
        case .strata:
            // Strata (Niko1221/Strata): ONE server process per run config
            // (`strata-<model>.json`). Unlike sushi there is no shared
            // store — the config names the pack, the engine binary, the
            // context and the decode flags, and the server loads that model
            // at STARTUP (that is the load). Model-level free/reload
            // afterwards is POST /v1/unload and /v1/load (`auto_load`
            // reloads on the next request), so an already-running server on
            // this port is adopted and asked to load instead of spawning a
            // second copy. Ports: per-model override, else settings default
            // 13000 (Strata's own default 8080 collides with llama.cpp).
            executable = resolvedStrataPython()
            let strataPort = perModelPort(for: model) != 0
                ? perModelPort(for: model)
                : settings.strataPort
            if strataStatus(port: strataPort).up {
                beginStrataLoad(model, port: strataPort)
                return
            }
            args += [resolvedStrataServerPy(),
                     "--engine", "strata",
                     "--config", model.path.path]
            statePort = strataPort
            args += ["--port", "\(statePort)"]
        }

        // Bind to localhost (security + convenience) and the chosen port.
        // oMLX, MTPLX, DS4 and Splash build their own bind flags (fixed
        // port, localhost default).
        if model.backend != .omlx && model.backend != .mtplx && model.backend != .ds4
            && model.backend != .mlxserve && model.backend != .splash
            && model.backend != .sushi && model.backend != .strata {
            args += ["--host", "127.0.0.1", "--port", "\(port)"]
        }

        // Append any extra args (per-model override or global).
        // We use a small parser to handle quoted args.
        // A4 fix: strip any `--host` the user supplied in extra args. The
        // app deliberately binds to 127.0.0.1 (loopback) so the unauthenticated
        // OpenAI-compatible endpoint is NOT exposed on the LAN. Since
        // llama-server/mlx honor the LAST `--host`, appending a user-supplied
        // `--host 0.0.0.0` AFTER our loopback binding would silently rebind
        // the server to all interfaces — a real security footgun for a
        // copy-pasted settings string. We drop `--host` (and its value) from
        // extras so the loopback binding always wins. Users who genuinely
        // want LAN exposure can run the CLI directly with explicit flags.
        // Also strip `--no-mmap` when the toggle already handles it.
        // 2026-09-15 audit: strip on the TOKEN array and append it directly —
        // never re-join a token list and re-parse it. That round-trip turned
        // quoted/escaped whitespace back into argv boundaries and defeated
        // the `--host` strip (and corrupted legitimate quoted values).
        var cleanExtraTokens = stripHostFlagTokens(parseArgs(effExtraArgs))
        if settings.noMmap {
            cleanExtraTokens.removeAll { $0 == "--no-mmap" }
        }
        if !cleanExtraTokens.isEmpty {
            args += cleanExtraTokens
        }

        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = args

        // Pre-flight: check the backend binary exists BEFORE attempting to
        // launch, rather than parsing Process.run()'s thrown NSError text
        // (whose exact wording/domain isn't something we control or should
        // depend on). This is also the one case worth a specific, actionable
        // message instead of the generic catch below — "file not found" is
        // meaningless to someone who's never installed llama.cpp; the fix is
        // one copy-pasteable command away.
        if !FileManager.default.isExecutableFile(atPath: executable) {
            let installHint: String
            switch model.backend {
            case .gguf: installHint = "brew install llama.cpp"
            case .mlx: installHint = "pip install mlx-lm"
            case .mlxvlm: installHint = "pip install mlx-vlm — e.g. uv pip install --python <venv>/bin/python mlx-vlm, then point Settings → Local → Backends at <venv>/bin/mlx_vlm.server"
            case .omlx: installHint = "brew install jundot/omlx/omlx — or install the oMLX wheel (see the oMLX docs)"
            case .mtplx: installHint = "pip install mtplx — install in ~/AI/envs/omlx-env with: source ~/AI/envs/omlx-env/bin/activate && pip install mtplx"
            case .ds4: installHint = "build the DwarfStar engine: git clone -b qwen3.8-flash-next https://github.com/ivanfioravanti/ds4-metal && make -j8 (ds4-server lands at the repo root)"
            case .mlxserve: installHint = "brew install mlx-serve (tap: ddalcu/mlx-serve) — or stage a release tarball from github.com/ddalcu/mlx-serve/releases"
            case .splash: installHint = "install the M1/M2 fork: download install-m1.sh from github.com/paperniuk/splash releases (release 1.3.2-m1.2) and run it — installs splash-m1 to /opt/homebrew/bin; on 1.3.x serve upstream models (mlx-community/Qwen3.8-27B-4bit) — the old -Splash packs no longer load"
            case .sushi: installHint = "brew install beamivalice/tap/sushi — or stage the release tarball from github.com/beamivalice/sushi/releases"
            case .strata: installHint = "install Strata from source: git clone https://github.com/Niko1221/Strata && cd Strata && ./setup.sh --yes --model Q2_0 (creates .venv and the strata-<model>.json run config), then point Settings → Backends → Strata at that folder"
            }
            var s = modelStates[model.id] ?? ModelState()
            s.isRunning = false
            s.pid = nil
            s.lastError = "\(model.backend.rawValue) engine not found at \(executable) — install with: \(installHint), or fix the path in Settings → Local → Backends."
            modelStates[model.id] = s
            NSSound.beep()
            return
        }

        // Capture the model ID by value (not the `model` reference) so
        // the termination handler can use it safely later.
        let modelId = model.id

        // When the process exits (cleanly or via signal), clear its state
        // and remove it from our `processes` map. The closure runs on a
        // background thread, so we hop to the main queue before mutating
        // `@Observable` state.
        task.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }

                // Only clear state if the PID still matches — a model
                // may have been reloaded before the old process exited.
                if var s = self.modelStates[modelId],
                   s.pid == task.processIdentifier {
                    s.isRunning = false
                    s.pid = nil
                    self.modelStates[modelId] = s
                }
                if self.processes[modelId] === task {
                    self.processes[modelId] = nil
                }
            }
        }

        // Redirect the child's stdout/stderr to /dev/null. The previous
        // implementation created a `Pipe()` but never read from it; the
        // local reference went out of scope as soon as this method
        // returned, the read end was closed, and the kernel pipe buffer
        // (~64KB on macOS) filled up the moment the child produced enough
        // log output. The child's `write(2)` would then block in the
        // kernel and the model server would freeze during loading. The
        // `llama` CLI captures per-model log files; this app does not,
        // so discarding the child's output is the correct behavior.
        let devnull: FileHandle = FileHandle(forWritingAtPath: "/dev/null") ?? FileHandle.nullDevice
        task.standardOutput = devnull
        task.standardError = devnull

        do {
            try task.run()

            // Record the process and update state. The PID comes from
            // `processIdentifier` (POSIX `pid_t`).
            processes[model.id] = task
            var s = modelStates[model.id] ?? ModelState()
            s.isRunning = true
            s.pid = task.processIdentifier
            s.port = statePort
            s.ctxSize = ctx
            s.lastError = nil   // clear any stale error from a prior failed load
            modelStates[model.id] = s
            // Keep `selected` honest: a running model is checked in the menu,
            // and "Unload Selected" reads `selected ∩ running`. Insert here so
            // the checkbox truthfully reflects set membership.
            selected.insert(model.id)
        } catch {
            // C-1 fix: don't swallow the failure. The most common cause is
            // a wrong/missing binary path (llama-server / mlx_lm.server),
            // which previously produced ZERO feedback — the model just
            // never appeared to load. Record the error in model state so
            // the menu can show it, and beep so the user notices.
            var s = modelStates[model.id] ?? ModelState()
            s.isRunning = false
            s.pid = nil
            s.lastError = "\(error.localizedDescription)"
            modelStates[model.id] = s
            NSSound.beep()
        }
    }

    /// Stop the server for a single model. Sends SIGTERM to the process
    /// (and falls back to SIGKILL after a short wait). Also handles
    /// externally-launched processes by killing them by PID.
    func unloadModel(_ model: ModelEntry) {
        assertMain()   // A3: all state mutation must happen on main
        // oMLX: one shared server. Unload frees JUST this model's memory
        // (POST /v1/models/<id>/unload) and deliberately leaves the
        // server running — it serves every other model under the root
        // and reloads models on demand. Before 2026-10-09, unloading ANY
        // oMLX entry killed the shared server and dropped every sibling
        // model's residency with it; stop the server itself with:
        // pkill -f 'omlx[- ]serve'.
        if model.backend == .omlx {
            let port = settings.omlxPort > 0 ? settings.omlxPort : 8000
            // Invalidate any in-flight load so its completion cannot put
            // the row back to running. If that load still lands resident
            // server-side, its completion fires ONE follow-up unload that
            // honours this stop (same rule as mlx-serve, 2026-09-16).
            omlxLoadEpoch[model.id] = (omlxLoadEpoch[model.id] ?? 0) + 1
            omlxPendingUnload.insert(model.id)
            let rel = omlxModelId(for: model)
            let leaf = model.path.lastPathComponent
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                // Best effort: try the store-relative id, then the folder
                // name (unload of an already-unloaded model answers 400,
                // which postOmlx counts as the desired end state).
                _ = self.postOmlx("unload", modelId: rel, port: port, timeout: 60)
                    || self.postOmlx("unload", modelId: leaf, port: port, timeout: 60)
                self.syncQueue.async { [weak self] in
                    self?.syncWithRunningProcesses()
                }
            }
            if var s = modelStates[model.id] {
                s.isRunning = false
                s.pid = nil
                modelStates[model.id] = s
            }
            selected.remove(model.id)
            return
        }
        // mlx-serve: ONE shared server. Unload frees JUST this model's
        // memory (POST /v1/unload-model) and deliberately leaves the server
        // running — it is the always-on agent endpoint (a LaunchAgent keeps
        // it up) and reloads models on demand. Server-side model ids are
        // the path relative to the store root; fall back to the folder name.
        if model.backend == .mlxserve {
            // mlx-serve: ONE shared server. Unload frees JUST this model's
            // memory (POST /v1/unload-model) and deliberately leaves the server
            // running — it is the always-on agent endpoint (a LaunchAgent keeps
            // it up) and reloads models on demand. Server-side model ids are
            // the path relative to the store root; fall back to the folder name.
            let rel = mlxServeModelId(for: model)
            let leaf = model.path.lastPathComponent
            let port = settings.mlxServePort > 0 ? settings.mlxServePort : 11234
            // Invalidate any in-flight load so its completion cannot put the
            // row back to running. If that load still lands resident
            // server-side, the completion fires ONE follow-up unload that
            // honours this stop (2026-09-16: without this, stopping a model
            // could be undone by a load that was already in flight).
            mlxServeLoadEpoch[model.id] = (mlxServeLoadEpoch[model.id] ?? 0) + 1
            mlxServePendingUnload.insert(model.id)
            // Best effort: try the store-relative id, then the folder name.
            if !postMlxServe("unload-model", modelId: rel, port: port, timeout: 10) {
                _ = postMlxServe("unload-model", modelId: leaf, port: port, timeout: 10)
            }
            if var s = modelStates[model.id] {
                s.isRunning = false
                s.pid = nil
                modelStates[model.id] = s
            }
            selected.remove(model.id)
            return
        }
        // Strata: ONE server per model, and the server keeps running with
        // the model freed (POST /v1/unload, `auto_load` reloads on the next
        // request). Stopping the row frees 38 GB without paying the ~40 s
        // cold start again; the process itself goes away with Stop Server.
        if model.backend == .strata {
            let pmPort = perModelPort(for: model)
            let port = pmPort != 0 ? pmPort : settings.strataPort
            strataLoadEpoch[model.id] = (strataLoadEpoch[model.id] ?? 0) + 1
            strataPendingUnload.insert(model.id)
            let modelId = model.name
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                _ = self.postStrata("unload", modelId: modelId, port: port, timeout: 60)
                self.syncQueue.async { [weak self] in
                    self?.syncWithRunningProcesses()
                }
            }
            if var s = modelStates[model.id] {
                s.isRunning = false
                s.pid = nil
                modelStates[model.id] = s
            }
            selected.remove(model.id)
            return
        }
        // sushi: same shared-server semantics as mlx-serve — unload frees
        // JUST this model (POST /v1/unload-model) and the server stays up
        // (stop the server itself with: pkill -f 'sushi serve').
        if model.backend == .sushi {
            let rel = sushiModelId(for: model)
            let leaf = model.path.lastPathComponent
            let port = settings.sushiPort > 0 ? settings.sushiPort : 12345
            sushiLoadEpoch[model.id] = (sushiLoadEpoch[model.id] ?? 0) + 1
            sushiPendingUnload.insert(model.id)
            if !postSushi("unload-model", modelId: rel, port: port, timeout: 10) {
                _ = postSushi("unload-model", modelId: leaf, port: port, timeout: 10)
            }
            if var s = modelStates[model.id] {
                s.isRunning = false
                s.pid = nil
                modelStates[model.id] = s
            }
            selected.remove(model.id)
            return
        }
        // Send SIGTERM via exactly one path:
        //   - Owned process (`processes[id]`): use `Process.terminate()`
        //     which sends SIGTERM and lets the `terminationHandler`
        //     clear state.
        //   - External process (only PID in `modelStates`): use
        //     `kill(2)` directly since we have no `Process` object.
        // The `else if` is critical — doing both would double-signal
        // the process, and after the first SIGTERM kills it the PID
        // could be recycled by an unrelated process before the second
        // `kill()` fires.
        if let p = processes[model.id] {
            p.terminate()
            processes[model.id] = nil
        } else if let s = modelStates[model.id], let pid = s.pid {
            kill(pid, SIGTERM)
        }

        // Clear local state.
        if var s = modelStates[model.id] {
            s.isRunning = false
            s.pid = nil
            modelStates[model.id] = s
        }
        // No longer running → uncheck in the menu.
        selected.remove(model.id)
    }

    /// Stop every running model. Used by the "Unload All" button and on
    /// app quit. Syncs state first so we don't miss externally-launched
    /// processes.
    ///
    /// PIDs of externally-launched processes are expected to already be
    /// in `modelStates` from the background sync timer. We do NOT call
    /// `collectExternalStatesFromPS()` here — a hanging `ps` would block
    /// the main thread and freeze the menu bar / prevent quitting.
    func unloadAll() {
        assertMain()   // A3: all state mutation must happen on main
        // Iterate over a snapshot of keys (we mutate `modelStates` inside
        // `unloadModel`).
        for id in Array(processes.keys) {
            if let m = models.first(where: { $0.id == id }) {
                unloadModel(m)
            }
        }
        // Now handle any remaining running models (those we don't have a
        // `Process` object for, e.g. externally launched).
        for (id, state) in modelStates where state.isRunning {
            if let m = models.first(where: { $0.id == id }) {
                unloadModel(m)
            } else {
                // No matching `ModelEntry` — just kill the PID.
                // H-4 fix: also clear the state here. Previously the
                // `modelStates[id]` entry kept `isRunning = true` until the
                // next 3s sync, so the "⏹ Unload All" button left stale
                // rows in the menu for up to 3 seconds when the model file
                // had been deleted out from under us.
                if let pid = state.pid {
                    kill(pid, SIGTERM)
                }
                var s = state
                s.isRunning = false
                s.pid = nil
                modelStates[id] = s
            }
        }
        // Everything stopped → clear the checked set.
        selected.removeAll()
    }

    /// Number of models currently running. Used by the UI to decide whether
    /// to offer selectable unloading (only meaningful with 2+ loaded).
    var runningCount: Int {
        modelStates.values.filter { $0.isRunning }.count
    }

    /// Unload a specific set of models by ID. Only the RUNNING models in the
    /// set are touched; selected-but-not-running IDs are ignored. Used by the
    /// "Unload Selected" action so the user can stop a chosen subset when
    /// several models are loaded at once (vs. the all-or-one alternatives).
    /// IDs that were unloaded are also removed from `selected` so the UI's
    /// checkboxes reflect the new state.
    func unloadSelected(_ ids: Set<String>) {
        assertMain()   // A3: all state mutation must happen on main
        for id in ids {
            guard state(forID: id).isRunning else { continue }
            if let m = models.first(where: { $0.id == id }) {
                unloadModel(m)
            } else if let s = modelStates[id], let pid = s.pid {
                // Running but no matching ModelEntry (file moved/deleted) —
                // kill by PID and clear state (same as unloadAll's else-branch).
                kill(pid, SIGTERM)
                var ns = s
                ns.isRunning = false
                ns.pid = nil
                modelStates[id] = ns
            }
            selected.remove(id)
        }
    }

    /// Look up runtime state by raw model ID (the `selected` set stores IDs,
    /// not `ModelEntry` values, so this avoids a models-array search when we
    /// only have the ID).
    private func state(forID id: String) -> ModelState {
        modelStates[id] ?? ModelState()
    }

    /// Atomically switch to a single model using the double-buffer strategy:
    ///
    /// 1. Load the new model on a **fresh** port (old models keep running
    ///    — no gap where the user has zero models loaded).
    /// 2. Poll for readiness (process alive + port bound, timeout ~5s).
    /// 3. If ready → unload all old models. If not → unload the new model
    ///    and keep the old ones running (rollback). The error is already in
    ///    `modelStates[model.id].lastError` from the C-1 catch.
    ///
    /// Contrast with the CLI's `switch` command which does an unload-all
    /// first, leaving the user with nothing if the new model fails to load.
    func switchModel(_ model: ModelEntry) {
        // Already running this model → no-op.
        guard !state(for: model).isRunning else { return }
        // Snapshot of what's currently running (for rollback).
        let oldRunning: [(model: ModelEntry, state: ModelState)] = models.compactMap { m in
            let s = state(for: m)
            guard s.isRunning && m.id != model.id else { return nil }
            return (m, s)
        }
        // Mark switching UI state.
        switchingTo = model.id

        // Step 1: load the target. `loadModel` picks a fresh port via
        // `nextAvailablePort()` which now (M-1) also probes the port with
        // a real bind() — since the old models still hold their ports, the
        // new model gets a different one automatically. Runs on main (it
        // mutates @Observable state).
        loadModel(model)

        // Capture the chosen port now (on main) so the background poll never
        // has to read `modelStates` for it.
        let targetPort = modelStates[model.id]?.port ?? 0

        // Step 2: poll for readiness OFF the main thread. The previous
        // implementation ran this `Thread.sleep` poll loop (up to 5s) on the
        // calling thread — which is main, since `switchModel` is invoked from
        // a SwiftUI button — freezing the entire menu bar for the duration of
        // the switch. Run the poll on the shared serial `syncQueue` (the same
        // queue the `ps` reconciler uses, so the two can never overlap and
        // race on the shared dictionaries) and hop the final mutation back to
        // main.
        syncQueue.async { [weak self] in
            guard let self = self else { return }
            let deadline = Date().addingTimeInterval(5.0)
            var isReady = false
            while Date() < deadline {
                // Snapshot the PID on main each iteration (the dictionaries are
                // main-thread state). Cheap, and keeps the heavy waiting off main.
                let pid: Int32? = DispatchQueue.main.sync {
                    let s = self.modelStates[model.id]
                    return (s?.isRunning == true) ? s?.pid : nil
                }
                guard let livePid = pid else {
                    break  // process died → loadModel already recorded the error
                }
                if kill(livePid, 0) == 0 && targetPort > 0 && !Self.portIsFree(targetPort) {
                    // Process alive AND port is bound (not free) → ready.
                    isReady = true
                    break
                }
                Thread.sleep(forTimeInterval: 0.25)
            }

            DispatchQueue.main.async {
                if isReady {
                    // Step 3: swap complete — unload old models.
                    for entry in oldRunning {
                        self.unloadModel(entry.model)
                    }
                } else {
                    // Step 4: rollback — new model failed, unload it.
                    self.unloadModel(model)
                }
                self.switchingTo = nil
            }
        }
    }

    /// Find the smallest unused port starting at `defaultPort`.
    /// Used when no per-model port has been set.
    ///
    /// M-1 fix: in addition to skipping ports we already track as in-use,
    /// probe each candidate with a real `bind()` to localhost so we also
    /// skip ports held by processes we don't manage (another app, a stale
    /// server, a different tool). Previously we'd hand out a port that was
    /// taken by an unmanaged process, `llama-server` would fail to bind,
    /// and (pre-C-1) the failure was swallowed silently.
    private func nextAvailablePort() -> Int {
        let usedPorts = Set(modelStates.values.compactMap { $0.isRunning ? $0.port : nil })
        var port = settings.defaultPort
        // Cap the search so a fully-saturated range can't loop forever.
        let maxPort = min(settings.defaultPort + 200, 65535)
        while port <= maxPort {
            if !usedPorts.contains(port) && Self.portIsFree(port) {
                return port
            }
            port += 1
        }
        // Fall back to the default if nothing probed free (the spawn will
        // surface the bind error via C-1 rather than hang here).
        return settings.defaultPort
    }

    /// Probe whether a TCP port is free by attempting a `bind()` on
    /// 127.0.0.1. Returns true if the bind succeeds (port available). The
    /// socket is closed immediately; this is a best-effort check (a TOCTOU
    /// race is possible but harmless — the spawn surfaces any real
    /// collision via C-1). Async-signal-unsafe; main/background only.
    static func portIsFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return true }   // can't probe → assume free
        defer { close(fd) }
        // SO_REUSEADDR so a recently-closed port in TIME_WAIT doesn't read
        // as taken.
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port)).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bindResult == 0
    }

    /// Resolve the `mlx_vlm.server` executable for vision models. Order:
    /// saved setting → MLX_VLM_SERVER env → `which` → Python user-install
    /// bins (numeric version order) → common project venvs. Empty result
    /// surfaces the app's actionable install hint instead of a silent
    /// "file not found".
    func resolvedMlxVlmServerPath() -> String {
        if !settings.mlxVlmServerPath.isEmpty {
            return (settings.mlxVlmServerPath as NSString).expandingTildeInPath
        }
        let env = ProcessInfo.processInfo.environment["MLX_VLM_SERVER"] ?? ""
        if !env.isEmpty { return (env as NSString).expandingTildeInPath }
        if let p = Self.whichExecutable("mlx_vlm.server") { return p }
        let home = NSHomeDirectory()
        let pyBase = home + "/Library/Python"
        if let dirs = try? FileManager.default.contentsOfDirectory(atPath: pyBase) {
            let ordered = dirs.filter { $0 != "." && $0 != ".." }
                              .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            for d in ordered {
                let p = "\(pyBase)/\(d)/bin/mlx_vlm.server"
                if FileManager.default.isExecutableFile(atPath: p) { return p }
            }
        }
        // Project venvs (the common place a portable mlx-vlm install lands).
        let projects = home + "/Projects"
        if let dirs = try? FileManager.default.contentsOfDirectory(atPath: projects) {
            for d in dirs.sorted() where !d.hasPrefix(".") {
                for venv in ["/.venv-mlx/bin/mlx_vlm.server", "/.venv/bin/mlx_vlm.server"] {
                    let p = projects + "/" + d + venv
                    if FileManager.default.isExecutableFile(atPath: p) { return p }
                }
            }
        }
        return ""
    }

    /// `which <name>` via /usr/bin/env, returning nil when not on PATH.
    static func whichExecutable(_ name: String) -> String? {
        let which = Process()
        which.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        which.arguments = ["which", name]
        let pipe = Pipe()
        which.standardOutput = pipe
        which.standardError = FileHandle.nullDevice
        guard (try? which.run()) != nil else { return nil }
        which.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let out = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !out.isEmpty,
              FileManager.default.isExecutableFile(atPath: out) else { return nil }
        return out
    }

    /// Discover the `mlx_lm.server` executable path instead of hardcoding a
    /// Python version (L-7 fix). Tries, in order: `which mlx_lm.server` on
    /// PATH, then the per-version Python user-install bin dirs from newest
    /// to oldest. Returns the first hit, or a sensible 3.14 fallback so the
    /// Settings field is never empty (the user can still override it).
    static func discoverMLXServerPath() -> String {
        let home = NSHomeDirectory()
        // 1. PATH lookup via `which` (covers Homebrew, pipx, venvs on PATH).
        let which = Process()
        which.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        which.arguments = ["which", "mlx_lm.server"]
        let pipe = Pipe()
        which.standardOutput = pipe
        which.standardError = FileHandle.nullDevice
        if (try? which.run()) != nil {
            which.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let out = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines),
               !out.isEmpty, FileManager.default.isExecutableFile(atPath: out) {
                return out
            }
        }
        // 2. Probe Python user-install bin dirs, newest version first.
        let versions = ["3.14", "3.13", "3.12", "3.11", "3.10"]
        for v in versions {
            let p = "\(home)/Library/Python/\(v)/bin/mlx_lm.server"
            if FileManager.default.isExecutableFile(atPath: p) {
                return p
            }
        }
        // 3. Fallback — newest Python user-install; empty if none found.
        let pyBase = home + "/Library/Python"
        if let dirs = try? FileManager.default.contentsOfDirectory(atPath: pyBase) {
            // NUMERIC order — string order puts "3.9" above "3.14" and would
            // pick the stale python3.9 mlx_lm (no qwen3_5 model support).
            let ordered = dirs.filter { $0 != "." && $0 != ".." }
                              .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            for d in ordered {
                let p = "\(pyBase)/\(d)/bin/mlx_lm.server"
                if FileManager.default.isExecutableFile(atPath: p) { return p }
            }
        }
        return ""
    }

    /// Shared helper for finding companion GGUF files (e.g. mmproj) that
    /// match a base model by name with quantization stripped. The `prefix`
    /// parameter selects the companion type (e.g. "mmproj").
    ///
    /// Example: `gemma-4-12B-it-Q4_K_M.gguf` with prefix `"mmproj"` matches
    /// `mmproj-gemma-4-12B-it-Q8_0.gguf`.
    ///
    /// Matching strategy:
    ///   1. Name-based: strip quantization from the model name, look for
    ///      `<prefix>-<stripped>*` in the same directory.
    ///   2. Fallback: if name-based fails, find ANY `<prefix>-*.gguf` in
    ///      the same directory. This handles models with non-standard
    ///      naming (e.g. QAT builds where the mmproj is named
    ///      `mmproj-BF16.gguf` instead of `mmproj-<modelname>-Q8_0.gguf`).
    ///
    /// Returns the first alphabetically-sorted match, or nil if none.
    private func findCompanion(for modelURL: URL, prefix: String) -> URL? {
        let dir = modelURL.deletingLastPathComponent()
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        ) else { return nil }

        // Step 1: name-based matching — strip quantization, look for
        // `<prefix>-<stripped>*`.
        // L-3 fix: strip ALL quant suffixes via regex instead of a handful
        // of hardcoded ones. Covers -Q2_K…-Q8_0, K-quants, I-quants
        // (-IQ4_NL), and float types (-F16/-F32/-BF16). Matches the CLI's
        // `sed -E 's/-Q[0-9]+(_[0-9]+)?(_K)?(_[A-Z]+)?$//'` behavior.
        let base = modelURL.deletingPathExtension().lastPathComponent
        let stripped = base.replacingOccurrences(
            of: #"-(Q\d+(_\d+)?(_K)?(_[A-Z]+)?|IQ\d+(_[A-Z]+)+|F16|F32|BF16)$"#,
            with: "",
            options: .regularExpression
        )

        let pattern = "\(prefix)-\(stripped)"
        let nameMatches = entries.filter {
            $0.lastPathComponent.hasPrefix(pattern) && $0.pathExtension == "gguf"
        }
        if let first = nameMatches.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first {
            return first
        }

        // Step 2: fallback — find any `<prefix>-*.gguf` in the directory.
        // This catches models with non-standard naming (e.g. QAT builds,
        // generic mmproj files like `mmproj-BF16.gguf`).
        let fallbackMatches = entries.filter {
            $0.lastPathComponent.hasPrefix("\(prefix)-") && $0.pathExtension == "gguf"
        }
        return fallbackMatches.sorted { $0.lastPathComponent < $1.lastPathComponent }.first
    }

    /// Read the architecture string from a GGUF file header.
    /// Reads only the first ~8 KB which contains all metadata KV pairs.
    /// Returns nil on any error (not a valid GGUF, file not found, etc.).
    /// GGUF type codes: 0=uint8, 1=int8, 2=uint16, 3=int16, 4=uint32, 5=int32,
    /// 6=float32, 7=bool, 8=string, 9=array, 10=uint64, 11=int64, 12=float64,
    /// 13=float16, 14=bfloat16.
    private func readGgufArchitecture(_ url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { fh.closeFile() }
        let data = fh.readData(ofLength: 8192)
        guard data.count >= 24 else { return nil }
        let bytes = [UInt8](data)
        // Verify GGUF magic
        guard bytes[0] == 0x47, bytes[1] == 0x47, bytes[2] == 0x55, bytes[3] == 0x46 else { return nil }
        // Read GGUF version (uint32 little-endian at offset 4)
        let version = UInt32(bytes[4]) | (UInt32(bytes[5]) << 8) | (UInt32(bytes[6]) << 16) | (UInt32(bytes[7]) << 24)
        // Read kv_count — uint64 at offset 16
        let kvCount: UInt64 = UInt64(bytes[16]) | (UInt64(bytes[17]) << 8) | (UInt64(bytes[18]) << 16) | (UInt64(bytes[19]) << 24) |
                              (UInt64(bytes[20]) << 32) | (UInt64(bytes[21]) << 40) | (UInt64(bytes[22]) << 48) | (UInt64(bytes[23]) << 56)
        // Start of KV pairs: skip magic(4) + version(4) + tensor_count(8) + kv_count(8) = 24
        var offset = 24
        for _ in 0..<min(Int(kvCount), 200) {
            guard offset + 4 < data.count else { return nil }
            // Key length: uint64 for v3+, uint32 for v1/v2
            let keyLen: Int
            if version >= 3 {
                guard offset + 8 <= data.count else { return nil }
                keyLen = Int(bytes[offset]) | (Int(bytes[offset+1]) << 8) | (Int(bytes[offset+2]) << 16) | (Int(bytes[offset+3]) << 24) |
                        (Int(bytes[offset+4]) << 32) | (Int(bytes[offset+5]) << 40) | (Int(bytes[offset+6]) << 48) | (Int(bytes[offset+7]) << 56)
                offset += 8
            } else {
                keyLen = Int(bytes[offset]) | (Int(bytes[offset+1]) << 8) | (Int(bytes[offset+2]) << 16) | (Int(bytes[offset+3]) << 24)
                offset += 4
            }
            guard offset + keyLen + 4 <= data.count else { return nil }
            let key = String(data: data[offset..<offset + keyLen], encoding: .utf8) ?? ""
            offset += keyLen
            // Value type (uint32)
            let valType = UInt32(bytes[offset]) | (UInt32(bytes[offset+1]) << 8) | (UInt32(bytes[offset+2]) << 16) | (UInt32(bytes[offset+3]) << 24)
            offset += 4
            if key == "general.architecture" && valType == 8 {
                // String value: read length + content
                let strLen: Int
                if version >= 3 {
                    guard offset + 8 <= data.count else { return nil }
                    strLen = Int(bytes[offset]) | (Int(bytes[offset+1]) << 8) | (Int(bytes[offset+2]) << 16) | (Int(bytes[offset+3]) << 24) |
                            (Int(bytes[offset+4]) << 32) | (Int(bytes[offset+5]) << 40) | (Int(bytes[offset+6]) << 48) | (Int(bytes[offset+7]) << 56)
                    offset += 8
                } else {
                    guard offset + 4 <= data.count else { return nil }
                    strLen = Int(bytes[offset]) | (Int(bytes[offset+1]) << 8) | (Int(bytes[offset+2]) << 16) | (Int(bytes[offset+3]) << 24)
                    offset += 4
                }
                guard offset + strLen <= data.count else { return nil }
                return String(data: data[offset..<offset + strLen], encoding: .utf8)
            } else {
                // Skip value by type
                if valType == 8 { // string
                    let strLen: Int
                    if version >= 3 {
                        guard offset + 8 <= data.count else { return nil }
                        strLen = Int(bytes[offset]) | (Int(bytes[offset+1]) << 8) | (Int(bytes[offset+2]) << 16) | (Int(bytes[offset+3]) << 24) |
                                (Int(bytes[offset+4]) << 32) | (Int(bytes[offset+5]) << 40) | (Int(bytes[offset+6]) << 48) | (Int(bytes[offset+7]) << 56)
                        offset += 8
                    } else {
                        guard offset + 4 <= data.count else { return nil }
                        strLen = Int(bytes[offset]) | (Int(bytes[offset+1]) << 8) | (Int(bytes[offset+2]) << 16) | (Int(bytes[offset+3]) << 24)
                        offset += 4
                    }
                    offset += strLen
                } else if valType == 0 || valType == 1 || valType == 7 { offset += 1 } // uint8, int8, bool
                else if valType == 2 || valType == 3 { offset += 2 } // uint16, int16
                else if valType == 4 || valType == 5 || valType == 6 || valType == 13 || valType == 14 { offset += 4 } // uint32, int32, float32, float16, bfloat16
                else if valType == 10 || valType == 11 || valType == 12 { offset += 8 } // uint64, int64, float64
                else { return nil } // array (9) or unknown
            }
        }
        return nil
    }

    /// Find a matching `mmproj-*.gguf` vision projection file for a model.
    private func findMmproj(for modelURL: URL) -> URL? {
        findCompanion(for: modelURL, prefix: "mmproj")
    }

    /// Find a matching `mtp-*.gguf` draft model file for MTP speculation.
    /// Checks both the model's own directory and a `MTP/` subdirectory
    /// (HuggingFace convention). Returns nil if none found — the model
    /// may have MTP built into the GGUF itself (infix -mtp- in name).
    private func findMtpDraftModel(for modelURL: URL) -> URL? {
        let dir = modelURL.deletingLastPathComponent()
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        ) else { return nil }
        // Step 1: look for mtp-*.gguf in the same directory
        if let match = entries.filter({
            $0.lastPathComponent.hasPrefix("mtp-") && $0.pathExtension == "gguf"
        }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first {
            return match
        }
        // Step 2: check MTP/ subdirectory (HuggingFace convention)
        let mtpDir = dir.appendingPathComponent("MTP", isDirectory: true)
        guard let mtpEntries = try? fm.contentsOfDirectory(
            at: mtpDir, includingPropertiesForKeys: nil
        ) else { return nil }
        return mtpEntries.filter {
            $0.pathExtension == "gguf"
        }.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first
    }

    /// Find a matching `dflash-*.gguf` DFlash drafter for a model.
    /// Same-directory companion lookup (e.g. Muse Glimmer's
    /// dflash-kquant.gguf next to the main model file).
    private func findDflashDraftModel(for modelURL: URL) -> URL? {
        let dir = modelURL.deletingLastPathComponent()
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        ) else { return nil }
        return entries.filter {
            $0.lastPathComponent.hasPrefix("dflash-") && $0.pathExtension == "gguf"
        }.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first
    }



    /// Split a free-form "extra args" string into argv-style tokens.
    /// Honors single and double quotes so `--prompt "hello world"` parses
    /// as two tokens: `--prompt` and `hello world`.
    private func parseArgs(_ s: String) -> [String] {
        var args: [String] = []
        var current = ""
        var quoteChar: Character? = nil   // A5 fix: track which quote is open
        var escaped = false
        for ch in s {
            // M-8 fix: honor backslash escapes. A `\` makes the next char
            // literal (so `\"` is a literal quote, `\ ` a literal space)
            // instead of toggling quote state or splitting the token.
            if escaped {
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if (ch == "\"" || ch == "'") && quoteChar == nil {
                // Opening a quote.
                quoteChar = ch
            } else if ch == quoteChar {
                // Closing the SAME quote char that opened it. This fixes the
                // bug where `--prompt "it's"` toggled quote state on `'`
                // inside a double-quoted string, mis-splitting into three
                // tokens instead of two. POSIX shells only close on the
                // matching opener.
                quoteChar = nil
            } else if ch == " " && quoteChar == nil {
                if !current.isEmpty { args.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        // A trailing lone backslash is kept literally rather than dropped.
        if escaped { current.append("\\") }
        if !current.isEmpty { args.append(current) }
        return args
    }

    /// A4 fix: remove a `--host <value>` (or `--host=<value>`) pair from
    /// free-form extra-args tokens. The app forces `--host 127.0.0.1` for
    /// loopback security; a user-supplied `--host` in extra args must not
    /// override that (llama-server/mlx honor the LAST occurrence).
    /// `--port` is left alone — port selection is handled by the app's
    /// allocator and a user override there is not a security boundary.
    ///
    /// 2026-09-15 audit fix: operate on the token ARRAY end-to-end. The
    /// previous version filtered tokens and re-joined them with single
    /// spaces, and the caller re-parsed that string — so a token whose
    /// whitespace came from quoting or escaping (`--alias "local --host
    /// 0.0.0.0"`) was re-split on the second parse and became a real
    /// `--host 0.0.0.0` AFTER the loopback binding, silently rebinding the
    /// engine to all interfaces. Same class of bug also corrupted
    /// legitimate quoted values (e.g. `--chat-template "/p a/t.jinja"`).
    /// Never re-join a token list just to re-parse it.
    private func stripHostFlagTokens(_ tokens: [String]) -> [String] {
        var filtered: [String] = []
        var skipNext = false
        for tok in tokens {
            if skipNext { skipNext = false; continue }
            if tok == "--host" {
                skipNext = true        // drop the value token too
                continue
            }
            if tok.hasPrefix("--host=") { continue }
            filtered.append(tok)
        }
        return filtered
    }

    // MARK: - Sync with external processes
    // ----------------------------------------------------------------------------
    //  The companion `llama` CLI can launch `llama-server` / `mlx_lm.server`
    //  processes independently of this app. To keep the menu bar accurate,
    //  we periodically scan `ps` output, parse out any model-related
    //  processes, and reconcile `modelStates` with reality.

    /// Merge externally-discovered running processes into `modelStates`.
    /// Clears stale entries and garbage-collects models no longer on disk.
    /// Must be called on the main thread (accesses `@Observable` state).
    private func mergeExternalStates(_ externalStates: [String: (pid: Int32, port: Int, ctx: Int)]) {
        assertMain()   // A3: called from syncWithRunningProcesses' main hop
        // Merge: for each external process, mark its model as running
        // with the observed PID/port/ctx.
        for (id, ext) in externalStates {
            var s = modelStates[id] ?? ModelState()
            let wasRunning = s.isRunning
            s.isRunning = true
            // A1 fix: don't let a `ps` parse clobber the authoritative
            // port/ctx of a model THIS app launched. `ps` output can be
            // truncated (long command lines get cut, dropping --port or
            // --ctx-size), and the previous code unconditionally overwrote
            // our known-good values every 3s — making an app-owned model
            // flicker to "port 0" if its line was truncated. For app-owned
            // models we keep our own port/ctx; for purely external models
            // (CLI-launched) we trust `ps` as the only source. When `ps`
            // parsed a 0 for port/ctx, always keep any existing non-zero
            // value rather than blanking it.
            let appOwned = processes[id] != nil
            if appOwned {
                s.pid = s.pid ?? ext.pid
                if s.port == 0, ext.port > 0 { s.port = ext.port }
                if s.ctxSize == 0, ext.ctx > 0 { s.ctxSize = ext.ctx }
            } else {
                s.pid = ext.pid
                if ext.port > 0 || s.port == 0 { s.port = ext.port }
                if ext.ctx > 0 || s.ctxSize == 0 { s.ctxSize = ext.ctx }
            }
            modelStates[id] = s
            // Only auto-check on transition to running (newly discovered).
            // Don't re-insert on every poll — that would override a user uncheck.
            if !wasRunning {
                selected.insert(id)
            }
        }
        // Clear stale state: any model we previously thought was
        // running but that doesn't show up in `ps` anymore is now
        // stopped. Also drop entries whose backing model no longer
        // exists on disk so the dictionaries don't grow forever.
        let knownIDs = Set(models.map { $0.id })
        for id in Array(modelStates.keys) {
            guard let s = modelStates[id] else { continue }
            if s.isRunning && externalStates[id] == nil {
                // The `ps` scan may legitimately miss a running
                // process: regex fails on paths with spaces, output
                // truncated, or the process is mid-startup/shutdown.
                // Before clearing state, verify the PID is actually
                // dead via `kill(pid, 0)` (which sends no signal —
                // it just tests for existence). This prevents
                // loaded models from falsely appearing stopped.
                // mlx-serve / oMLX / sushi: the shared server's process
                // says nothing about THIS model (always-on for mlx-serve;
                // one process serving every model under its root for
                // oMLX/sushi). A clean residency read that omits the
                // model is authoritative: it is unloaded → clear the row.
                let isMlxServe = models.first(where: { $0.id == id })?.backend == .mlxserve
                let isSushi = models.first(where: { $0.id == id })?.backend == .sushi
                let isOmlx = models.first(where: { $0.id == id })?.backend == .omlx
                if (isMlxServe && mlxServeResidencyKnown) || (isSushi && sushiResidencyKnown)
                    || (isOmlx && omlxResidencyKnown) {
                    var cleared = s
                    cleared.isRunning = false
                    cleared.pid = nil
                    modelStates[id] = cleared
                    selected.remove(id)
                } else if let pid = s.pid, kill(pid, 0) == 0 {
                    // PID alive — keep the running state.
                } else {
                    var cleared = s
                    cleared.isRunning = false
                    cleared.pid = nil
                    modelStates[id] = cleared
                    // No longer running → drop from the checked set so the
                    // menu checkbox clears.
                    selected.remove(id)
                }
            }
            if !knownIDs.contains(id) {
                modelStates[id] = nil
                processes[id] = nil
            }
        }
    }

    /// Reconcile `modelStates` with the actual set of running server
    /// processes on the system. Called every 3s by the timer in `init`.
    ///
    /// This method is safe to call from any thread. The `ps` spawn and
    /// pipe reads happen synchronously on the calling thread; the
    /// dictionary mutations are then hopped to the main queue because
    /// `modelStates` is observed by SwiftUI.
    func syncWithRunningProcesses() {
        // Run `ps` on whatever thread we were called from. Callers fire
        // this from the background `syncQueue`, so a slow `ps` can no
        // longer freeze the main thread.
        let externalStates = collectExternalStatesFromPS()

        DispatchQueue.main.async { [weak self] in
            self?.mergeExternalStates(externalStates)
        }

        // Both run on syncQueue (the only caller); network + file I/O
        // stay off the main thread, mutations hop back to main.
        checkIdleTTL()
        consumeAgentEvents()
    }

    // MARK:   TTL auto-unload
    //
    //  Every 10th sync tick (~30 s) probe each running, unpinned GGUF
    //  model's /slots endpoint. Any change in the response body counts as
    //  activity (n_past/n_decoded move when requests are processed, and
    //  persist afterwards — so activity between polls is still detected).
    //  A model whose response is unchanged for `ttlMinutes` is unloaded.
    //  MLX has no slots endpoint and is exempt. Only touched from syncQueue.

    private var slotActivity: [String: (sig: Int, lastActive: Date)] = [:]
    private var ttlTick = 0

    private func checkIdleTTL() {
        ttlTick += 1
        guard ttlTick % 10 == 0 else { return }
        // UserDefaults is thread-safe; `settings` is main-owned, avoid it here.
        let ttlMin = UserDefaults.standard.integer(forKey: "ttlMinutes")
        guard ttlMin > 0 else {
            if !slotActivity.isEmpty { slotActivity.removeAll() }
            return
        }

        // Snapshot running, unpinned GGUF models on main (same main.sync
        // pattern the unload path already uses on this queue).
        var candidates: [(model: ModelEntry, port: Int)] = []
        DispatchQueue.main.sync {
            for m in self.models where m.backend == .gguf {
                let st = self.state(for: m)
                if st.isRunning, st.port > 0,
                   !self.perModelSetting("pinned", default: false, for: m) {
                    candidates.append((m, st.port))
                }
            }
        }

        let now = Date()
        var toUnload: [(ModelEntry, Int)] = []
        for (model, port) in candidates {
            guard let body = fetchSlots(port: port) else {
                // 501/404/timeout — endpoint off (pre---slots launch) or
                // busy; never TTL a model we cannot observe.
                slotActivity[model.id] = nil
                continue
            }
            let sig = body.hashValue
            if let prev = slotActivity[model.id], prev.sig == sig {
                if now.timeIntervalSince(prev.lastActive) > Double(ttlMin) * 60 {
                    toUnload.append((model, ttlMin))
                }
            } else {
                slotActivity[model.id] = (sig, now)
            }
        }
        // Prune entries for models no longer candidates so a re-load
        // starts a fresh clock.
        let candidateIDs = Set(candidates.map { $0.model.id })
        slotActivity = slotActivity.filter { candidateIDs.contains($0.key) }

        for (model, minutes) in toUnload {
            slotActivity[model.id] = nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.unloadModel(model)
                self.postNotification(title: "LM Switcher",
                                      body: "Unloaded \(model.name) — idle for \(minutes) min.")
            }
        }
    }

    /// Synchronous GET of /slots; nil unless HTTP 200.
    private func fetchSlots(port: Int) -> Data? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/slots") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        var result: Data? = nil
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 { result = data }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 3.0)
        return result
    }

    // MARK:   Agent action notifications
    //
    //  lm-switcher-mcp appends one JSON line per successful mutation to
    //  events.jsonl; we drain the file each tick and post a notification
    //  per event (gated by the notifyAgentActions setting). Draining even
    //  when notifications are off keeps the file from growing unbounded.

    private func consumeAgentEvents() {
        let path = NSHomeDirectory() + "/.local/share/llama-menubar/events.jsonl"
        guard let fh = FileHandle(forUpdatingAtPath: path) else { return }
        defer { try? fh.close() }
        // A7 fix: take an exclusive advisory lock for the read+truncate
        // window. The MCP process appends one JSONL line per agent action;
        // without a lock, a line appended between our `readDataToEndOfFile`
        // and our `truncate(atOffset: 0)` would be destroyed (the truncate
        // zeros it out). `flock(LOCK_EX)` blocks the MCP's append briefly
        // (or the MCP retries) so the consume is atomic. LOCK_NB avoids
        // blocking this sync-tick caller if the MCP holds the lock — we
        // simply skip this tick and retry next cycle.
        let fd = fh.fileDescriptor
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { return }
        // Under the exclusive lock the MCP cannot append between our read and
        // truncate, so reading to EOF then zeroing is atomic and no events
        // are lost. (Without the lock, a line appended in that window would
        // be destroyed by the truncate.)
        let data = fh.readDataToEndOfFile()
        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else {
            _ = flock(fd, LOCK_UN)
            return
        }
        // Seek back to start and truncate to 0 (we've consumed everything).
        try? fh.seek(toOffset: 0)
        try? fh.truncate(atOffset: 0)
        _ = flock(fd, LOCK_UN)

        // Parse first, regardless of the notify toggle — the Agent
        // Activity feed is pull-based history and must not depend on
        // whether push notifications are also enabled.
        var parsed: [AgentEvent] = []
        for line in text.split(separator: "\n") {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let action = obj["action"] as? String,
                  let model = obj["model"] as? String else { continue }
            let ts = (obj["ts"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
            parsed.append(AgentEvent(action: action, model: model, port: obj["port"] as? Int, timestamp: ts))
        }
        guard !parsed.isEmpty else { return }

        let notify = UserDefaults.standard.object(forKey: "notifyAgentActions") as? Bool ?? true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.recentAgentEvents.append(contentsOf: parsed)
            if self.recentAgentEvents.count > 20 {
                self.recentAgentEvents.removeFirst(self.recentAgentEvents.count - 20)
            }
            guard notify else { return }
            for ev in parsed {
                var body = "Agent \(ev.action) \(ev.model)"
                if let port = ev.port { body += " on :\(port)" }
                self.postNotification(title: "LM Switcher", body: body)
            }
        }
    }

    /// Post a user notification. No-ops when running outside an app bundle
    /// (UNUserNotificationCenter aborts without one — e.g. bare-binary runs).
    private func postNotification(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString,
                                             content: content, trigger: nil))
        }
    }

    /// Spawn `/bin/ps` synchronously and parse its output into a
    /// `[modelID : (pid, port, ctx)]` map. This call is potentially
    /// long-running (it blocks on `ps` finishing), so callers should
    /// invoke it off the main thread.
    private func collectExternalStatesFromPS() -> [String: (pid: Int32, port: Int, ctx: Int)] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-ax", "-o", "pid=,command="]
        let pipe = Pipe()
        task.standardOutput = pipe
        // Redirect stderr to /dev/null to avoid pipe leak.
        if let dn = FileHandle(forWritingAtPath: "/dev/null") {
            task.standardError = dn
        } else {
            task.standardError = FileHandle.nullDevice
        }
        do {
            try task.run()
        } catch {
            // If `ps` itself failed (very unusual), bail out.
            return [:]
        }
        // CRITICAL ordering: read the pipe to completion BEFORE
        // `waitUntilExit()`. `ps -ax` on a busy system easily exceeds the
        // ~64KB kernel pipe buffer; if we wait for exit first, `ps` blocks
        // on `write(2)` once the buffer fills (because nobody is draining
        // the read end) and `waitUntilExit()` deadlocks — the sync hangs and
        // running models never get detected ("All stopped" even when they're
        // up). `readDataToEndOfFile()` drains as `ps` writes, so the child
        // never blocks; then the wait returns immediately.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let output = String(data: data, encoding: .utf8) ?? ""

        var externalStates: [String: (pid: Int32, port: Int, ctx: Int)] = [:]
        // Reset per tick: only the mlx-serve / sushi / oMLX branches
        // below may set these true.
        mlxServeResidencyKnown = false
        sushiResidencyKnown = false
        omlxResidencyKnown = false

        for line in output.split(separator: "\n") {
            let s = String(line)
            // MTPLX servers exec as `python -m mtplx.server.openai ...` —
            // argv never contains "mtplx serve" (the CLI form is replaced
            // by exec). Match the module name as well (2026-09-10 fix),
            // otherwise externally/CLI-launched mtplx servers stay
            // invisible to the 3s sync and can never be adopted.
            guard s.contains("llama-server") || s.contains("mlx_lm.server")
                || s.contains("mlx_vlm.server")
                || s.contains("omlx serve") || s.contains("omlx-server")
                || s.contains("mtplx.server") || s.contains("mtplx serve")
                || s.contains("ds4-server")
                || (s.contains("Splash-M1/") && s.contains("server.py"))
                || (s.contains("serve/server.py") && s.contains("--config"))
                || s.range(of: #"^\s*\d+\s+(?:\S*/)?mlx-serve\s+serve(\s|$)"#, options: .regularExpression) != nil
                || s.range(of: #"^\s*\d+\s+(?:\S*/)?sushi\s+serve(\s|$)"#, options: .regularExpression) != nil else { continue }

            // oMLX: one server serves every model under the oMLX root.
            // The process renames itself to `omlx-server` (and may be
            // reparented to launchd when its launcher exits) — match both
            // spellings. Residency, not
            // process liveness: this server is not per-model and loads
            // models from disk lazily, so map ONLY the models it reports
            // as resident (GET /v1/models/status; the plain /v1/models
            // list carries no loaded flag and is ASCII-sorted — order
            // must never be read as truth). When the probe fails the flag
            // stays false and the merge keeps prior state instead of
            // reading "absent" as "unloaded". Before 2026-10-09 this
            // mapped ALL oMLX entries → loading one row painted every
            // sibling as loaded.
            if s.contains("omlx serve") || s.contains("omlx-server") {
                let trimmed = s.drop(while: { $0 == " " })
                let pidStr = trimmed.prefix(while: { $0.isNumber })
                guard let pid = Int32(pidStr), pid > 0 else { continue }
                let port = settings.omlxPort > 0 ? settings.omlxPort : 8000
                let loaded = omlxLoadedModelIds(port: port)
                omlxResidencyKnown = loaded != nil
                for m in models where m.backend == .omlx {
                    if let loaded = loaded,
                       !loaded.contains(omlxModelId(for: m)),
                       !loaded.contains(m.path.lastPathComponent) { continue }
                    externalStates[m.id] = (pid: pid, port: port, ctx: 0)
                }
                continue
            }

            // mlx-serve: ONE server serves every model in its store (the
            // LaunchAgent's or a manually spawned one). Map it onto every
            // discovered .mlxserve entry with the observed pid/port.
            // Match the REAL argv (command token = `.../mlx-serve serve`),
            // not mere text mentioning it — a `grep mlx-serve serve` or a
            // shell wrapper quoting the string must never be adopted as a
            // server (it would attach a bogus pid and duplicate the port).
            if s.range(of: #"^\s*\d+\s+(?:\S*/)?mlx-serve\s+serve(\s|$)"#, options: .regularExpression) != nil {
                let trimmed = s.drop(while: { $0 == " " })
                let pidStr = trimmed.prefix(while: { $0.isNumber })
                guard let pid = Int32(pidStr), pid > 0 else { continue }
                var port = settings.mlxServePort > 0 ? settings.mlxServePort : 11234
                if let pm = s.range(of: #"--port (\d+)"#, options: .regularExpression),
                   let p = Int(String(s[pm].split(separator: " ").last ?? "")) {
                    port = p
                }
                // Residency, not process liveness: this server is always-on
                // (LaunchAgent) and loads models from disk lazily, so map
                // ONLY the models it currently reports as loaded. When the
                // probe fails the flag stays false and the merge keeps prior
                // state instead of reading "absent" as "unloaded".
                let loaded = mlxServeLoadedModelIds(port: port)
                mlxServeResidencyKnown = loaded != nil
                for m in models where m.backend == .mlxserve {
                    if let loaded = loaded, !loaded.contains(mlxServeModelId(for: m)) { continue }
                    externalStates[m.id] = (pid: pid, port: port, ctx: 0)
                }
                continue
            }

            // Strata: ONE server per run config, so argv's --config path
            // identifies the row. Residency comes from /v1/models
            // (`status.value == "loaded"`), not from the socket: the engine
            // keeps answering while the model is unloaded and reloads it on
            // the next request, so a live port alone proves nothing.
            if s.contains("serve/server.py") && s.contains("--config") {
                let trimmed = s.drop(while: { $0 == " " })
                let pidStr = trimmed.prefix(while: { $0.isNumber })
                guard let pid = Int32(pidStr), pid > 0 else { continue }
                var port = settings.strataPort > 0 ? settings.strataPort : 13000
                if let pm = s.range(of: #"--port (\d+)"#, options: .regularExpression),
                   let p = Int(String(s[pm].split(separator: " ").last ?? "")) {
                    port = p
                }
                guard let cm = s.range(of: #"--config (\S+)"#, options: .regularExpression) else { continue }
                let cfg = String(s[cm].split(separator: " ").last ?? "")
                if strataStatus(port: port).loaded {
                    for m in models where m.backend == .strata && m.path.path == cfg {
                        externalStates[m.id] = (pid: pid, port: port, ctx: 0)
                    }
                }
                continue
            }

            // sushi: same shape as mlx-serve — ONE server serves every
            // model in its store; residency (not process liveness) is the
            // truth. Anchored on the REAL argv (`.../sushi serve` as the
            // command token) so text merely mentioning the string is
            // never adopted as a server.
            if s.range(of: #"^\s*\d+\s+(?:\S*/)?sushi\s+serve(\s|$)"#, options: .regularExpression) != nil {
                let trimmed = s.drop(while: { $0 == " " })
                let pidStr = trimmed.prefix(while: { $0.isNumber })
                guard let pid = Int32(pidStr), pid > 0 else { continue }
                var port = settings.sushiPort > 0 ? settings.sushiPort : 12345
                if let pm = s.range(of: #"--port (\d+)"#, options: .regularExpression),
                   let p = Int(String(s[pm].split(separator: " ").last ?? "")) {
                    port = p
                }
                var ctx = 0
                if let pm = s.range(of: #"--ctx-size (\d+)"#, options: .regularExpression),
                   let c = Int(String(s[pm].split(separator: " ").last ?? "")) {
                    ctx = c
                }
                let loaded = sushiLoadedModelIds(port: port)
                sushiResidencyKnown = loaded != nil
                for m in models where m.backend == .sushi {
                    if let loaded = loaded, !loaded.contains(sushiModelId(for: m)) { continue }
                    externalStates[m.id] = (pid: pid, port: port, ctx: ctx)
                }
                continue
            }

            // Splash (paperniuk/splash M1/M2 fork): the launcher execs as
            // `python3 -u …/Splash-M1/<ver>/server/server.py <model>/target
            // <model>/draft … --model org/repo --port N`. The child engine
            // (`…/engine/splash serve-native …`) carries no `server.py`, so
            // only the real server line matches — one pid per server. The
            // model DIRECTORY is the positional arg `<…>/Splash/models/
            // <org>/<repo>` and maps 1:1 onto a discovered entry; paths
            // contain spaces ("Application Support"), so the regex crosses
            // them up to the `/target` boundary.
            if s.contains("Splash-M1/") && s.contains("server.py") {
                let trimmed = s.drop(while: { $0 == " " })
                let pidStr = trimmed.prefix(while: { $0.isNumber })
                guard let pid = Int32(pidStr), pid > 0 else { continue }
                var port = settings.splashPort > 0 ? settings.splashPort : 8095
                if let pm = s.range(of: #"--port (\d+)"#, options: .regularExpression) {
                    port = Int(String(s[pm].split(separator: " ").last ?? "")) ?? port
                }
                // Resolve the model dir from the KNOWN Splash root, not a
                // lazy regex. `(/.+?Splash/models/[^ ]+?)/target` anchors on
                // the FIRST "/" of the whole argv, so group 1 swallowed
                // `…/Splash-M1/<ver>/python/bin/python3 -u …/server.py ` and
                // the id never matched a discovered entry — the row stayed
                // "stopped" while :8081 was serving (bug hit 2026-10-20).
                // UserDefaults, not `settings`: this runs off-main.
                let rootOverride = UserDefaults.standard.string(forKey: "splashModelDir") ?? ""
                let splashRoot = rootOverride.isEmpty
                    ? NSHomeDirectory() + "/Library/Application Support/Splash/models"
                    : rootOverride
                var splashDir: String?
                if let rr = s.range(of: splashRoot + "/") {
                    var comp = String(s[rr.upperBound...].prefix(while: { $0 != " " }))
                    if comp.hasSuffix("/target") { comp.removeLast("/target".count) }
                    if !comp.isEmpty { splashDir = splashRoot + "/" + comp }
                }
                guard let modelDir = splashDir,
                      models.contains(where: { $0.id == modelDir }) else { continue }
                externalStates[modelDir] = (pid: pid, port: port, ctx: 0)
                continue
            }

            // A2 fix: use NSRegularExpression with an explicit capture group
            // for the model path, instead of slicing the full match by a
            // hardcoded `dropFirst(dropLen)` count. The slice approach worked
            // only by coincidence (the prefix length happened to match), and
            // it returned the full match range rather than group 1. Capture
            // groups are robust to pattern tweaks.
            let mPattern: String
            if s.contains("llama-server") || s.contains("ds4-server") {
                // H-3 fix: allow spaces inside the path. The old pattern
                // `-m (\/[^\s]+\.gguf)` stopped at the first space, so a
                // model at "/Users/x/My Models/g.gguf" captured only
                // "/Users/x/My" and never matched a known ModelEntry.
                // GGUF paths always end in `.gguf`, so match lazily up to
                // the FIRST `.gguf` (the base model always comes before
                // --mmproj / --spec-draft-model companions, and ds4-server
                // carries `-m <main> --ple <sidecar>` with the main first).
                mPattern = #"-m (\/.+?\.gguf)"#
            } else {
                // MLX `--model` points at a directory (no extension). Match
                // everything up to the next ` --` flag boundary or end of
                // line, so spaces in the directory name are preserved.
                mPattern = #"--model (\/.+?)(?= --|$)"#
            }
            var pathStr: String?
            if let re = try? NSRegularExpression(pattern: mPattern, options: []) {
                let nsr = NSRange(s.startIndex..., in: s)
                if let m = re.firstMatch(in: s, options: [], range: nsr),
                   m.numberOfRanges >= 2, let r = Range(m.range(at: 1), in: s) {
                    pathStr = String(s[r])
                }
            }
            guard var path = pathStr else { continue }
            path = path.trimmingCharacters(in: .whitespaces)

            let trimmed = s.drop(while: { $0 == " " })
            let pidStr = trimmed.prefix(while: { $0.isNumber })
            // A2 fix: reject pid == 0. A garbled/truncated `ps` line that
            // fails to parse previously coerced to 0; `kill(0, 0)` then
            // reported "alive" forever (pid 0 is always testable), so the
            // model got stuck showing as running with PID 0. Drop the line
            // instead — better to miss a model than to wedge its state.
            guard let pid = Int32(pidStr), pid > 0 else { continue }

            var port = 0
            if let pm = s.range(of: #"--port (\d+)"#, options: .regularExpression) {
                port = Int(String(s[pm].split(separator: " ").last ?? "0")) ?? 0
            }
            var ctx = 0
            if let pm = s.range(of: #"--ctx-size (\d+)"#, options: .regularExpression) {
                ctx = Int(String(s[pm].split(separator: " ").last ?? "0")) ?? 0
            }
            // DS4 (ds4-server) uses `--ctx N`; the `--ctx-size` pattern
            // above can never match it (no space after "--ctx"), so try
            // the DS4 spelling as a fallback.
            if ctx == 0, let pm = s.range(of: #"--ctx (\d+)"#, options: .regularExpression) {
                ctx = Int(String(s[pm].split(separator: " ").last ?? "0")) ?? 0
            }
            externalStates[path] = (pid, port, ctx)
        }
        return externalStates
    }

    // MARK: - Settings
    // ----------------------------------------------------------------------------
    //  Settings are persisted to `UserDefaults` under the bundle's domain
    //  (`local.llama-menubar`). The companion `llama` CLI shares the same
    //  domain via `defaults read local.llama-menubar ...`, so both tools
    //  see the same configuration.

    /// Load all settings from `UserDefaults`, applying defaults for any
    /// missing keys.
    func loadSettings() {
        let d = UserDefaults.standard
        // Models dir: default to ~/models if not set.
        settings.modelsDir = d.string(forKey: "modelsDir")
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("models").path
        // Extra scan roots (e.g. local SSD GGUFs while modelsDir is external).
        settings.extraModelsDirs = d.stringArray(forKey: "extraModelsDirs") ?? []
        // Port: 0 means "not set" in UserDefaults, so apply our default.
        settings.defaultPort = d.integer(forKey: "defaultPort")
        if settings.defaultPort == 0 { settings.defaultPort = 8080 }
        // Same for ctx size.
        settings.defaultCtxSize = d.integer(forKey: "defaultCtxSize")
        if settings.defaultCtxSize == 0 { settings.defaultCtxSize = 4096 }
        // Backend binary paths: have sensible defaults for both Homebrew
        // and Python user installs.
        settings.llamaServerPath = d.string(forKey: "llamaServerPath")
            ?? "/opt/homebrew/bin/llama-server"
        settings.mlxServerPath = d.string(forKey: "mlxServerPath")
            ?? Self.discoverMLXServerPath()
        settings.mlxVlmServerPath = d.string(forKey: "mlxVlmServerPath") ?? ""
        // oMLX: binary auto-resolved at launch; dir defaults to ~/AI/models/omlx;
        // port 8000 is the oMLX convention.
        settings.omlxServerPath = d.string(forKey: "omlxServerPath") ?? ""
        settings.omlxModelDir = d.string(forKey: "omlxModelDir") ?? ""
        settings.omlxPort = d.integer(forKey: "omlxPort")
        if settings.omlxPort == 0 { settings.omlxPort = 8000 }

        // MTPLX settings.
        settings.mtplxServerPath = d.string(forKey: "mtplxServerPath") ?? ""
        let mp = d.integer(forKey: "mtplxPort")
        settings.mtplxPort = mp == 0 ? 8085 : mp
        let md = d.integer(forKey: "mtplxDepth")
        settings.mtplxDepth = md == 0 ? 3 : md
        settings.mtplxProfile = d.string(forKey: "mtplxProfile") ?? "turbo"

        // DS4 (DwarfStar) settings.
        settings.ds4ServerPath = d.string(forKey: "ds4ServerPath") ?? ""
        settings.ds4ModelDir = d.string(forKey: "ds4ModelDir") ?? ""
        let dsp = d.integer(forKey: "ds4Port")
        settings.ds4Port = dsp == 0 ? 8090 : dsp

        // mlx-serve (ddalcu) settings.
        settings.mlxServeServerPath = d.string(forKey: "mlxServeServerPath") ?? ""
        settings.mlxServeModelDir = d.string(forKey: "mlxServeModelDir") ?? ""
        let msp = d.integer(forKey: "mlxServePort")
        settings.mlxServePort = msp == 0 ? 11234 : msp

        // Splash settings. NOTE (fixed 2026-09-29): these keys were missing
        // from load/save entirely — splash path/dir/port selections were
        // forgotten across app restarts.
        settings.splashServerPath = d.string(forKey: "splashServerPath") ?? ""
        settings.splashModelDir = d.string(forKey: "splashModelDir") ?? ""
        let slp = d.integer(forKey: "splashPort")
        settings.splashPort = slp == 0 ? 8095 : slp

        // sushi (beamivalice/sushi — the mlx-serve fork) settings.
        settings.sushiServerPath = d.string(forKey: "sushiServerPath") ?? ""
        settings.sushiModelDir = d.string(forKey: "sushiModelDir") ?? ""
        let shp = d.integer(forKey: "sushiPort")
        settings.sushiPort = shp == 0 ? 12345 : shp

        // Strata (Niko1221/Strata — its own Metal engine) settings.
        settings.strataEngineDir = d.string(forKey: "strataEngineDir") ?? ""
        settings.strataConfigDir = d.string(forKey: "strataConfigDir") ?? ""
        let stp = d.integer(forKey: "strataPort")
        settings.strataPort = stp == 0 ? 13000 : stp
        // App-wide extra args default to empty.
        settings.globalExtraArgs = d.string(forKey: "globalExtraArgs") ?? ""
        // Chat template override: empty = use built-in template.
        settings.chatTemplatePath = d.string(forKey: "chatTemplatePath") ?? ""

        // MTP toggle: ON by default when unset (matches the CLI's
        // pm_bool default — both surfaces must agree).
        settings.enableMtp = d.object(forKey: "enableMtp") as? Bool ?? true

        // DFlash drafter toggle: on by default (absent key reads as true).
        settings.enableDflash = d.object(forKey: "enableDflash") as? Bool ?? true

        // MCP agent access: off by default — absent key reads as false.
        settings.mcpEnabled = d.bool(forKey: "mcpEnabled")
        settings.allowSwapLoads = d.bool(forKey: "allowSwapLoads")
        settings.notifyAgentActions = d.object(forKey: "notifyAgentActions") as? Bool ?? true
        settings.ttlMinutes = d.integer(forKey: "ttlMinutes")

        // KV cache quantization.
        settings.kvCacheTypeK = d.string(forKey: "kvCacheTypeK") ?? "q8_0"
        settings.kvCacheTypeV = d.string(forKey: "kvCacheTypeV") ?? "q4_0"

        // Flash attention: on by default.
        settings.flashAttention = d.object(forKey: "flashAttention") as? Bool ?? true

        // Thinking: on by default (better for coding/tools).
        settings.thinkingEnabled = d.object(forKey: "thinkingEnabled") as? Bool ?? true

        // Reasoning suppression: on by default (Gemma 4 crashes OpenAI clients).
        settings.suppressReasoning = d.object(forKey: "suppressReasoning") as? Bool ?? true

        // Sampling defaults.
        let temp = d.double(forKey: "temperature")
        settings.temperature = temp == 0 ? 0.8 : temp
        let tp = d.double(forKey: "topP")
        settings.topP = tp == 0 ? 0.95 : tp
        settings.topK = d.integer(forKey: "topK") == 0 ? 20 : d.integer(forKey: "topK")
        let rp = d.double(forKey: "repeatPenalty")
        settings.repeatPenalty = rp == 0 ? 1.0 : rp
        settings.seed = d.integer(forKey: "seed")

        // Performance (llama-server only).
        settings.cpuThreads = d.integer(forKey: "cpuThreads")
        settings.batchSize = d.integer(forKey: "batchSize") == 0 ? 2048 : d.integer(forKey: "batchSize")
        settings.mlock = d.bool(forKey: "mlock")
        settings.noMmap = d.bool(forKey: "noMmap")

        // MLX-specific.
        settings.mlxMaxKvSize = d.integer(forKey: "mlxMaxKvSize")

        // OrcaRouter (optional cloud provider). The API key lives in the
        // macOS Keychain, not here — only non-secret config is persisted.
        settings.orcaEnabled = d.bool(forKey: "orcaEnabled")
        settings.orcaBaseURL = d.string(forKey: "orcaBaseURL") ?? OrcaRouter.defaultBaseURL
        let odm = d.string(forKey: "orcaDefaultModel") ?? ""
        settings.orcaDefaultModel = odm.isEmpty ? "orcarouter/auto" : odm
        settings.orcaActive = d.bool(forKey: "orcaActive")
    }

    /// Persist all settings to `UserDefaults`. Currently called by
    /// `SettingsView.onChange` handlers indirectly; `loadSettings` is the
    /// inverse.
    func saveSettings() {
        let d = UserDefaults.standard
        d.set(settings.modelsDir, forKey: "modelsDir")
        d.set(settings.extraModelsDirs, forKey: "extraModelsDirs")
        d.set(settings.defaultPort, forKey: "defaultPort")
        d.set(settings.defaultCtxSize, forKey: "defaultCtxSize")
        d.set(settings.llamaServerPath, forKey: "llamaServerPath")
        d.set(settings.mlxServerPath, forKey: "mlxServerPath")
        d.set(settings.mlxVlmServerPath, forKey: "mlxVlmServerPath")
        d.set(settings.omlxServerPath, forKey: "omlxServerPath")
        d.set(settings.omlxModelDir, forKey: "omlxModelDir")
        d.set(settings.omlxPort, forKey: "omlxPort")
        d.set(settings.mtplxServerPath, forKey: "mtplxServerPath")
        d.set(settings.mtplxPort, forKey: "mtplxPort")
        d.set(settings.mtplxDepth, forKey: "mtplxDepth")
        d.set(settings.mtplxProfile, forKey: "mtplxProfile")
        d.set(settings.ds4ServerPath, forKey: "ds4ServerPath")
        d.set(settings.ds4ModelDir, forKey: "ds4ModelDir")
        d.set(settings.ds4Port, forKey: "ds4Port")
        d.set(settings.mlxServeServerPath, forKey: "mlxServeServerPath")
        d.set(settings.mlxServeModelDir, forKey: "mlxServeModelDir")
        d.set(settings.mlxServePort, forKey: "mlxServePort")
        d.set(settings.splashServerPath, forKey: "splashServerPath")
        d.set(settings.splashModelDir, forKey: "splashModelDir")
        d.set(settings.splashPort, forKey: "splashPort")
        d.set(settings.sushiServerPath, forKey: "sushiServerPath")
        d.set(settings.sushiModelDir, forKey: "sushiModelDir")
        d.set(settings.sushiPort, forKey: "sushiPort")
        d.set(settings.strataEngineDir, forKey: "strataEngineDir")
        d.set(settings.strataConfigDir, forKey: "strataConfigDir")
        d.set(settings.strataPort, forKey: "strataPort")
        d.set(settings.globalExtraArgs, forKey: "globalExtraArgs")
        d.set(settings.chatTemplatePath, forKey: "chatTemplatePath")
        d.set(settings.enableMtp, forKey: "enableMtp")
        d.set(settings.enableDflash, forKey: "enableDflash")
        d.set(settings.mcpEnabled, forKey: "mcpEnabled")
        d.set(settings.allowSwapLoads, forKey: "allowSwapLoads")
        d.set(settings.notifyAgentActions, forKey: "notifyAgentActions")
        d.set(settings.ttlMinutes, forKey: "ttlMinutes")
        d.set(settings.kvCacheTypeK, forKey: "kvCacheTypeK")
        d.set(settings.kvCacheTypeV, forKey: "kvCacheTypeV")
        d.set(settings.flashAttention, forKey: "flashAttention")
        d.set(settings.thinkingEnabled, forKey: "thinkingEnabled")
        d.set(settings.suppressReasoning, forKey: "suppressReasoning")
        d.set(settings.temperature, forKey: "temperature")
        d.set(settings.topP, forKey: "topP")
        d.set(settings.topK, forKey: "topK")
        d.set(settings.repeatPenalty, forKey: "repeatPenalty")
        d.set(settings.seed, forKey: "seed")
        d.set(settings.cpuThreads, forKey: "cpuThreads")
        d.set(settings.batchSize, forKey: "batchSize")
        d.set(settings.mlock, forKey: "mlock")
        d.set(settings.noMmap, forKey: "noMmap")
        d.set(settings.mlxMaxKvSize, forKey: "mlxMaxKvSize")
        d.set(settings.orcaEnabled, forKey: "orcaEnabled")
        d.set(settings.orcaBaseURL, forKey: "orcaBaseURL")
        d.set(settings.orcaDefaultModel, forKey: "orcaDefaultModel")
        d.set(settings.orcaActive, forKey: "orcaActive")
    }
}

// MARK:   String extension
// -----------------------------------------------------------------------------
//  Small helper: trim trailing whitespace, including newlines. Used by
//  `syncWithRunningProcesses` to clean up MLX paths.

private extension String {
    /// Remove trailing spaces, tabs, newlines, and carriage returns.
    mutating func trimEnd() {
        while let last = self.last, last == " " || last == "\n" || last == "\r" {
            self.removeLast()
        }
    }
}
