import AppKit
import Foundation
import Photos

struct DownloadProgress {
    var completed = 0
    var total = 0
    var skipped = 0
    var failed = 0
    var currentFile = ""
    var bytesWritten: Int64 = 0
    var isRunning = false
    var finishedMessage: String?
    /// 0...1 for the file currently streaming, nil when nothing is mid-flight.
    var currentFileFraction: Double?
    /// True while the run is holding off after repeated failures -- a connection that
    /// has gone away, which on a laptop almost always means it slept.
    var isPaused = false
}

struct DownloadFailure: Identifiable {
    let id = UUID()
    let filename: String
    let assetID: String
    let reason: String
}

/// The whole run's shared response to a connection that has gone away.
///
/// Sleep, a dropped Wi-Fi link and iCloud throttling look identical from here: the
/// transfer in flight fails at once, and so does every transfer started after it. With
/// nothing to hold them back the drain loop empties the queue at the speed of failure,
/// which is how one closed lid turned an overnight run into thousands of "failed" rows
/// -- nearly all of them items that would have succeeded a minute later.
///
/// Three failures in a row shut the gate; one success opens it and forgets them.
/// Shutting again with no success in between lengthens the wait: 5s, 15s, 30s, 60s.
/// The waits are measured on `ContinuousClock`, which keeps counting while the Mac is
/// asleep, so a wait entered before an overnight sleep has long expired by the time the
/// machine comes back and the first attempt after waking is the one that counts.
///
/// ponytail: strikes are counted without looking at what the error was, so a run where
/// every asset genuinely fails pays the waits too -- under two minutes spread across a
/// whole run, against having to know which of PhotoKit's error codes mean "offline".
/// The one class sorted out before it gets here is the destination refusing writes
/// (`isDestinationError`), which ends the run instead. Ceiling: anything else that
/// fails every asset still reads as a connection problem. Upgrade path: classify the
/// connectivity errors and count only those.
actor DownloadGate {
    /// One corrupt asset fails on its own merits and must not stall the run; three in a
    /// row means something shared has broken.
    static let strikesBeforePause = 3
    private static let waits: [Duration] = [.seconds(5), .seconds(15), .seconds(30),
                                            .seconds(60)]
    /// Waiters poll in slices rather than parking on a continuation each: `wake()` and
    /// cancellation both land within one slice, and there is no bookkeeping to get wrong.
    private static let slice = Duration.milliseconds(250)

    private let onPause: @Sendable (Bool) -> Void
    private var strikes = 0
    private var escalation = 0
    private var shutUntil: ContinuousClock.Instant?

    init(onPause: @escaping @Sendable (Bool) -> Void = { _ in }) { self.onPause = onPause }

    var isPaused: Bool { shutUntil != nil }

    /// Returns when it is worth trying again. Every attempt passes through here, so a
    /// shut gate holds back the assets not yet started as well as the retries.
    func waitUntilOpen() async {
        while let until = shutUntil, ContinuousClock.now < until {
            do { try await Task.sleep(for: Self.slice) } catch { return }   // cancelled
        }
        if shutUntil != nil { open() }
    }

    func succeeded() {
        strikes = 0
        escalation = 0
        if shutUntil != nil { open() }
    }

    func failed() {
        strikes += 1
        // Already shut: the other transfers in flight are failing from the same cause,
        // and four concurrent failures are one outage, not four.
        guard strikes >= Self.strikesBeforePause, shutUntil == nil else { return }
        let wait = Self.waits[min(escalation, Self.waits.count - 1)]
        escalation += 1
        shutUntil = ContinuousClock.now.advanced(by: wait)
        onPause(true)
    }

    /// Waking from sleep is the one event that makes the rest of a wait pointless.
    func wake() {
        if shutUntil != nil { open() }
    }

    private func open() {
        shutUntil = nil
        onPause(false)
    }
}

// MARK: - Can the destination be written at all?

/// Why nothing can be saved to `url`, or nil when it can.
///
/// Asked before a run rather than learned from it: a destination that refuses every
/// write otherwise fails every asset, and the gate -- which cannot see the cause --
/// reads three failures in a row as a lost connection and says so. That is how a Windows
/// drive spent hours "waiting for the connection" with nothing reaching it. The test
/// file catches what the read-only flag does not: a folder the app has no permission
/// for, a share mounted read-only on the server side.
func destinationWriteProblem(at url: URL) -> String? {
    // The path is restored from a saved string, so on another Mac -- or with the drive
    // unplugged, or mounted as "easystore 1" -- it can name a folder that is not there.
    // Without this the probe fails with "the file .icloudgui-write-test-... doesn't
    // exist", which names our test file instead of the missing folder.
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder),
          isFolder.boolValue else {
        return "\(url.path) isn't there. If it's on an external drive, check the drive is "
            + "connected; otherwise choose the destination folder again."
    }
    if let readOnly = readOnlyProblem(at: url) { return readOnly }
    let name = (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]))?
        .volumeLocalizedName ?? url.lastPathComponent
    let probe = url.appendingPathComponent(".icloudgui-write-test-\(UUID().uuidString)")
    do {
        try Data().write(to: probe)
        try? FileManager.default.removeItem(at: probe)
        return nil
    } catch {
        return "Can't save to \(name): \(error.localizedDescription)"
    }
}

/// The read-only half of that, with no test file: cheap enough for the status bar to
/// ask on every redraw, so the warning is there when the destination is picked rather
/// than when Download is clicked.
func readOnlyProblem(at url: URL) -> String? {
    let values = try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey,
                                                   .volumeLocalizedNameKey,
                                                   .volumeLocalizedFormatDescriptionKey])
    guard values?.volumeIsReadOnly == true else { return nil }
    return describeReadOnly(volume: values?.volumeLocalizedName ?? url.lastPathComponent,
                            format: values?.volumeLocalizedFormatDescription)
}

/// The read-only message, apart from the filesystem lookup so it can be checked.
/// NTFS gets named outright: it is what a drive bought for Windows ships as, macOS
/// mounts it read-only, and the reader cannot be expected to know either fact.
func describeReadOnly(volume: String, format: String?) -> String {
    guard let format, format.localizedCaseInsensitiveContains("NTFS") else {
        return "\(volume) is read-only, so nothing can be saved to it."
    }
    return "\(volume) is a Windows (NTFS) drive, which macOS can read but not write to. "
        + "Erase it as APFS in Disk Utility to use it here."
}

/// True for errors that come from saving to the destination rather than from fetching
/// out of iCloud: read-only, no permission, out of space.
///
/// These are kept away from the gate. Waiting does not fix any of them, and counted as
/// strikes they would show as "waiting for the connection" -- naming the wrong cause,
/// on a run that will never get anywhere. Checks wrapped errors too, in case PhotoKit
/// reports a failed write to its target file as an error of its own around the cause.
func isDestinationError(_ error: Error) -> Bool {
    let ns = error as NSError
    switch ns.domain {
    case NSCocoaErrorDomain:
        if [NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError,
            NSFileWriteOutOfSpaceError].contains(ns.code) { return true }
    case NSPOSIXErrorDomain:
        if [EROFS, EACCES, EPERM, ENOSPC, EDQUOT].contains(Int32(ns.code)) { return true }
    default:
        break
    }
    guard let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error else { return false }
    return isDestinationError(underlying)
}

/// A save to the destination failed in a way waiting will not fix. Ends the run.
struct DestinationUnwritable: LocalizedError {
    let underlying: Error
    var errorDescription: String? { underlying.localizedDescription }
}

@MainActor
final class Downloader: ObservableObject {
    @Published private(set) var progress = DownloadProgress()
    @Published private(set) var failures: [DownloadFailure] = []

    private var task: Task<Void, Never>?
    private var ledger: DownloadLedger?
    private var log: RunLog?
    private var tagsRequested = 0
    private var tagsWritten = 0

    /// iCloud throttles aggressive parallel pulls, and each in-flight resource
    /// buffers on disk. Four is comfortably faster than serial without tripping it.
    private let maxConcurrent = 4

    /// Attempts per resource before it counts as failed. Attempts are not spent while
    /// the Mac is asleep -- the process is suspended, so nothing runs -- which leaves
    /// all five for the gap that is actually visible to the app: the few seconds Wi-Fi
    /// takes to come back after waking.
    private nonisolated static let maxAttempts = 5

    func cancel() {
        task?.cancel()
        task = nil
    }

    func start(assets: [PHAsset],
               destination: URL,
               existing: Set<String>,
               includeUnmodifiedOriginals: Bool,
               layout: FolderLayout,
               datePrefix: Bool,
               unfiled: UnfiledPlacement,
               writeFinderTags: Bool) {
        cancel()
        failures = []
        // Before anything is created there: a destination that takes no writes would
        // otherwise fail every asset and read as a lost connection for hours.
        if let problem = destinationWriteProblem(at: destination) {
            progress = DownloadProgress(finishedMessage: problem)
            return
        }
        progress = DownloadProgress(total: assets.count, isRunning: true)
        ledger = DownloadLedger(destination: destination)
        log = RunLog(destination: destination)
        tagsRequested = 0
        tagsWritten = 0
        log?.started(items: assets.count,
                     options: [layout.rawValue,
                               layout.needsAlbumIndex ? unfiled.rawValue : nil,
                               datePrefix ? "dated-names" : "plain-names",
                               includeUnmodifiedOriginals ? "with-originals" : "edited-only",
                               writeFinderTags ? "tags" : "no-tags"]
                        .compactMap { $0 }.joined(separator: " "))
        // Which power the run started on, because "it stopped overnight" and "it was on
        // battery" are the same sentence read a day apart.
        log?.note("power: \(currentPowerState().logLine)")

        task = Task { [weak self] in
            await self?.run(assets: assets,
                            destination: destination,
                            existing: existing,
                            includeUnmodifiedOriginals: includeUnmodifiedOriginals,
                            layout: layout,
                            datePrefix: datePrefix,
                            unfiled: unfiled,
                            writeFinderTags: writeFinderTags)
        }
    }

    private func run(assets: [PHAsset],
                     destination: URL,
                     existing: Set<String>,
                     includeUnmodifiedOriginals: Bool,
                     layout: FolderLayout,
                     datePrefix: Bool,
                     unfiled: UnfiledPlacement,
                     writeFinderTags: Bool) async {
        // A 200 GB library takes hours. Idle sleep would stall every transfer, so hold
        // the system awake for the run. Note this does not survive closing the lid --
        // that sleeps regardless.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .suddenTerminationDisabled,
                      .automaticTerminationDisabled],
            reason: "Downloading photos from iCloud")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        // Lid-close sleep is not preventable, so the run has to survive it instead:
        // the gate turns the burst of failures either side of a sleep into a pause.
        let gate = DownloadGate { [weak self] paused in
            Task { @MainActor in self?.report(paused: paused) }
        }
        let center = NSWorkspace.shared.notificationCenter
        let observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification,
                               object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.log?.note("system going to sleep mid-run (\(currentPowerState().logLine))")
                }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification,
                               object: nil, queue: .main) { [weak self] _ in
                // Without this the run sits out the remainder of a wait it entered
                // before the machine slept, which by now is telling it nothing.
                Task { @MainActor in
                    self?.log?.note("woke from sleep, retrying now")
                    await gate.wake()
                }
            },
        ]
        defer { for observer in observers { center.removeObserver(observer) } }

        // One pass over the albums up front beats a per-asset membership query.
        // Needed for tags, and unavoidable for the album layout: without it there is
        // no path to write to.
        var albumIndex: [String: AlbumPlacement] = [:]
        if writeFinderTags || layout.needsAlbumIndex {
            progress.currentFile = "Indexing albums…"
            albumIndex = await Task.detached(priority: .userInitiated) {
                buildAlbumMembershipIndex()
            }.value
            progress.currentFile = ""
        }

        // Bounded concurrency: keep `maxConcurrent` asset downloads in flight.
        // Returns why the run stopped early, when the destination stopped taking writes.
        let stopReason = await withTaskGroup(of: AssetOutcome.self,
                                             returning: String?.self) { group in
            var next = 0
            var inFlight = 0
            // Bound once here rather than capturing self inside each child task,
            // which Swift 6 rejects as a concurrent capture of a mutable binding.
            let reportProgress: @Sendable (String, Double) -> Void = { [weak self] name, fraction in
                Task { @MainActor in self?.report(file: name, fraction: fraction) }
            }

            func addTask() {
                guard next < assets.count else { return }
                let asset = assets[next]
                next += 1
                inFlight += 1
                let tags = writeFinderTags ? finderTags(for: asset, albumIndex: albumIndex) : []
                let albums = albumIndex[asset.localIdentifier] ?? AlbumPlacement()
                group.addTask {
                    await Self.download(asset: asset,
                                        destination: destination,
                                        existing: existing,
                                        includeUnmodifiedOriginals: includeUnmodifiedOriginals,
                                        layout: layout,
                                        datePrefix: datePrefix,
                                        unfiled: unfiled,
                                        tags: tags,
                                        albums: albums,
                                        gate: gate,
                                        onFileProgress: reportProgress)
                }
            }

            for _ in 0..<maxConcurrent { addTask() }

            var stop: String?
            while inFlight > 0, let outcome = await group.next() {
                inFlight -= 1
                apply(outcome)
                // Every asset after this would fail the same way: stop and say why.
                if let problem = outcome.destinationProblem { stop = problem; break }
                if Task.isCancelled { break }
                addTask()
            }
            group.cancelAll()
            return stop
        }

        ledger?.flush()
        progress.isRunning = false
        progress.isPaused = false
        progress.currentFileFraction = nil
        if let stopReason {
            let volume = volumeSpace(at: destination)?.name ?? destination.lastPathComponent
            progress.finishedMessage = "Stopped — can't save to \(volume): \(stopReason) " + summary()
        } else {
            progress.finishedMessage = Task.isCancelled
                ? "Cancelled after \(progress.completed) item\(progress.completed == 1 ? "" : "s")."
                : summary()
        }
        // Tagging failing quietly is how a broken feature shipped; say so either way.
        if writeFinderTags {
            log?.note("Finder tags written on \(tagsWritten) of \(tagsRequested) files")
        }
        log?.finished(progress.finishedMessage ?? "")
    }

    /// Live progress for the file currently streaming.
    ///
    /// ponytail: with four downloads in flight this shows whichever reported last,
    /// so the bar can jump between files. Ceiling: it is an activity indicator, not a
    /// precise per-item measure. Upgrade path: key progress by filename and surface a
    /// row per in-flight download.
    private func report(file: String, fraction: Double) {
        guard progress.isRunning else { return }
        progress.currentFile = file
        progress.currentFileFraction = fraction < 1 ? fraction : nil
    }

    /// The gate reports from whichever transfer shut it; this is the main-actor side.
    /// Logged as well as shown: a run that stopped for twenty minutes overnight should
    /// say so afterwards, not just while it is happening.
    private func report(paused: Bool) {
        guard progress.isRunning else { return }
        progress.isPaused = paused
        log?.note(paused ? "paused: repeated failures, waiting before the next attempt"
                         : "resumed")
    }

    private func apply(_ outcome: AssetOutcome) {
        progress.completed += 1
        tagsRequested += outcome.tagsRequested
        tagsWritten += outcome.tagsWritten
        progress.skipped += outcome.skipped
        progress.bytesWritten += outcome.bytes
        if let name = outcome.lastFilename { progress.currentFile = name }
        // Recorded here, on the main actor, so concurrent downloads serialize naturally.
        for entry in outcome.written {
            ledger?.record(assetID: entry.assetID, relativePath: entry.relativePath)
        }
        for failure in outcome.failures {
            progress.failed += 1
            failures.append(failure)
            log?.failed(filename: failure.filename,
                        assetID: failure.assetID,
                        reason: failure.reason)
        }
    }

    private func summary() -> String {
        let written = progress.completed - progress.failed
        var parts = ["Downloaded \(written) item\(written == 1 ? "" : "s")"]
        if progress.bytesWritten > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: progress.bytesWritten,
                                                   countStyle: .file))
        }
        if progress.skipped > 0 { parts.append("\(progress.skipped) already present") }
        if progress.failed > 0 { parts.append("\(progress.failed) failed") }
        return parts.joined(separator: " · ") + "."
    }

    // MARK: - Per-asset work (off the main actor)

    private struct WrittenFile {
        let assetID: String
        let relativePath: String
    }

    private struct AssetOutcome {
        var bytes: Int64 = 0
        var skipped = 0
        var failures: [DownloadFailure] = []
        var written: [WrittenFile] = []
        var lastFilename: String?
        var tagsRequested = 0
        var tagsWritten = 0
        /// Set when a save to the destination failed in a way that ends the run.
        var destinationProblem: String?
    }

    private nonisolated static func download(
        asset: PHAsset,
        destination: URL,
        existing: Set<String>,
        includeUnmodifiedOriginals: Bool,
        layout: FolderLayout,
        datePrefix: Bool,
        unfiled: UnfiledPlacement,
        tags: [String],
        albums: AlbumPlacement,
        gate: DownloadGate,
        onFileProgress: @escaping @Sendable (String, Double) -> Void
    ) async -> AssetOutcome {
        var outcome = AssetOutcome()
        let resources = PHAssetResource.assetResources(for: asset)
        let plan = planResources(types: resources.map(\.type),
                                 includeUnmodifiedOriginals: includeUnmodifiedOriginals)

        for planned in plan {
            if Task.isCancelled { return outcome }
            let resource = resources[planned.index]
            // One path for most layouts, one per album for the album layout.
            let paths = relativePaths(creationDate: asset.creationDate,
                                      filename: resourceFilename(resource),
                                      role: planned.role,
                                      layout: layout,
                                      datePrefix: datePrefix,
                                      albums: albums,
                                      unfiled: unfiled)
            guard let first = paths.first else { continue }
            outcome.lastFilename = (first as NSString).lastPathComponent

            // Membership in the pre-built index, not a fileExists() call: on a NAS the
            // latter is a network round trip per file.
            var remaining = paths.filter { !existing.contains($0) }
            outcome.skipped += paths.count - remaining.count
            guard !remaining.isEmpty else { continue }

            // A copy already on disk is a free source for the remaining album folders.
            // This is the "photo added to an album after it was backed up" case, and it
            // must not pull the resource down from iCloud a second time.
            var source = paths.first { existing.contains($0) }
                .map { destination.appendingPathComponent($0) }

            if source == nil {
                let relative = remaining.removeFirst()
                let name = (relative as NSString).lastPathComponent
                do {
                    let written = try await writeWithRetry(
                        resource: resource,
                        to: destination.appendingPathComponent(relative),
                        root: destination,
                        creationDate: asset.creationDate,
                        tags: tags,
                        gate: gate,
                        onProgress: { onFileProgress(name, $0) })
                    outcome.bytes += written.bytes
                    if written.tagCount > 0 {
                        outcome.tagsRequested += 1
                        if written.tagged { outcome.tagsWritten += 1 }
                    }
                    // Record the path actually used -- uniqueURL may have disambiguated it.
                    outcome.written.append(WrittenFile(assetID: asset.localIdentifier,
                                                       relativePath: written.relativePath))
                    source = destination.appendingPathComponent(written.relativePath)
                } catch {
                    // Cancelling is not a failure, and now that a transfer can be
                    // waiting at the gate when Cancel is pressed, this is the path a
                    // cancelled run takes out of here. Recording it would put a row per
                    // in-flight item in the error list and the log.
                    if Task.isCancelled { return outcome }
                    outcome.failures.append(
                        DownloadFailure(filename: name,
                                        assetID: asset.localIdentifier,
                                        reason: error.localizedDescription))
                    if error is DestinationUnwritable {
                        outcome.destinationProblem = error.localizedDescription
                        return outcome
                    }
                    continue   // nothing on disk to mirror from
                }
            }

            guard let origin = source else { continue }
            for relative in remaining {
                do {
                    let mirrored = try mirror(origin,
                                              to: destination.appendingPathComponent(relative),
                                              root: destination,
                                              creationDate: asset.creationDate,
                                              tags: tags)
                    outcome.bytes += mirrored.bytes
                    outcome.written.append(WrittenFile(assetID: asset.localIdentifier,
                                                       relativePath: mirrored.relativePath))
                } catch {
                    outcome.failures.append(
                        DownloadFailure(filename: (relative as NSString).lastPathComponent,
                                        assetID: asset.localIdentifier,
                                        reason: error.localizedDescription))
                    if isDestinationError(error) {
                        outcome.destinationProblem = error.localizedDescription
                        return outcome
                    }
                }
            }
        }
        return outcome
    }

    /// Internal, not private, only so `SelfCheck` can exercise the link-or-copy path
    /// against a real filesystem. Nothing else calls it.
    struct MirrorResult {
        let bytes: Int64
        let relativePath: String
    }

    /// Puts a second name on a file already on disk, so one photo can sit in every
    /// album folder it belongs to.
    ///
    /// Hardlink first: five albums then cost one photo's worth of disk rather than five,
    /// which is the difference between an album layout being usable on a full library
    /// and not. Not every volume obliges -- some SMB shares refuse links outright -- so a
    /// refused link falls back to a real copy, which is correct and merely larger. Run
    /// totals follow suit: a link adds no bytes because it wrote none.
    nonisolated static func mirror(_ source: URL,
                                   to target: URL,
                                   root: URL,
                                   creationDate: Date?,
                                   tags: [String]) throws -> MirrorResult {
        let fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(),
                               withIntermediateDirectories: true)
        let finalURL = uniqueURL(target) { fm.fileExists(atPath: $0.path) }

        var bytes: Int64 = 0
        do {
            try fm.linkItem(at: source, to: finalURL)
        } catch {
            try fm.copyItem(at: source, to: finalURL)
            bytes = ((try? fm.attributesOfItem(atPath: finalURL.path))?[.size] as? Int64) ?? 0
        }
        // A hardlink shares the source's inode, so these are already right for it; they
        // matter for the copy fallback, and re-applying them costs nothing either way.
        applyTimestamps(to: finalURL, creationDate: creationDate)
        applyFinderTags(to: finalURL, tags: tags)
        return MirrorResult(bytes: bytes, relativePath: relativize(finalURL, under: root))
    }

    /// Path of `url` relative to `root`, falling back to the bare filename.
    private nonisolated static func relativize(_ url: URL, under root: URL) -> String {
        let prefix = root.standardizedFileURL.path + "/"
        let full = url.standardizedFileURL.path
        return full.hasPrefix(prefix) ? String(full.dropFirst(prefix.count))
                                      : url.lastPathComponent
    }

    private struct WriteResult {
        let bytes: Int64
        let relativePath: String
        let tagged: Bool
        let tagCount: Int
    }

    /// `write`, attempted up to `maxAttempts` times through the run's gate.
    ///
    /// Retrying the write rather than requeueing the asset is deliberate: `existing` is
    /// a snapshot taken before the run, so an asset put back on the queue after writing
    /// some of its files would not recognise its own output and would write a second,
    /// disambiguated copy of it. A retry here resumes exactly one file, and `write`
    /// clears the `.part` left by the failed attempt before starting over.
    private nonisolated static func writeWithRetry(
        resource: PHAssetResource,
        to target: URL,
        root: URL,
        creationDate: Date?,
        tags: [String],
        gate: DownloadGate,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> WriteResult {
        var lastError: Error = CancellationError()
        for _ in 1...maxAttempts {
            await gate.waitUntilOpen()
            if Task.isCancelled { throw CancellationError() }
            do {
                let result = try await write(resource: resource, to: target, root: root,
                                             creationDate: creationDate, tags: tags,
                                             onProgress: onProgress)
                await gate.succeeded()
                return result
            } catch {
                // Not a strike: waiting does not make a full or read-only disk writable.
                if isDestinationError(error) { throw DestinationUnwritable(underlying: error) }
                lastError = error
                await gate.failed()
            }
        }
        // Reported with the last attempt's error, which is the one that describes the
        // state the run is actually in.
        throw lastError
    }

    /// Streams one resource to disk. Writes to a sibling `.part` file and renames
    /// on success so an interrupted run never leaves a truncated photo behind.
    private nonisolated static func write(resource: PHAssetResource,
                                          to target: URL,
                                          root: URL,
                                          creationDate: Date?,
                                          tags: [String],
                                          onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> WriteResult {
        let fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(),
                               withIntermediateDirectories: true)

        // Breaks same-name collisions between *different* assets, which recur across
        // devices and years. The chosen name is what gets recorded in the ledger.
        let finalURL = uniqueURL(target) { fm.fileExists(atPath: $0.path) }
        let partURL = finalURL.appendingPathExtension("part")
        try? fm.removeItem(at: partURL)

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true   // this is what pulls it down from iCloud
        options.progressHandler = onProgress    // fires on an arbitrary queue

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: partURL,
                                                       options: options) { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            }
        }

        try fm.moveItem(at: partURL, to: finalURL)
        applyTimestamps(to: finalURL, creationDate: creationDate)
        let tagged = applyFinderTags(to: finalURL, tags: tags)
        let attributes = try? fm.attributesOfItem(atPath: finalURL.path)
        return WriteResult(bytes: (attributes?[.size] as? Int64) ?? 0,
                           relativePath: relativize(finalURL, under: root),
                           tagged: tagged, tagCount: tags.count)
    }
}
