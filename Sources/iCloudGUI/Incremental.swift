import Foundation
import Photos

/// A file an asset should produce: where it goes, and how big it is if PhotoKit knows.
struct PlannedFile: Equatable {
    let path: String
    /// `PHAssetResource.dataSize`, new in macOS 27. Apple documents it as nil until the
    /// resource's "download/processing is complete" -- which for the iCloud-only assets
    /// this app exists to fetch is the common case, not the exception. Kept optional and
    /// counted separately rather than coerced to zero: a total that treats unknown as
    /// nothing is a total that cheerfully says a 200 GB run fits in 10 GB.
    let bytes: Int64?
}

/// The three things the planner needs from one `PHAssetResource`, lifted out of
/// PhotoKit so a plan can be built from remembered facts instead of a fresh query.
struct ResourceFacts: Equatable {
    let type: PHAssetResourceType
    let filename: String
    let bytes: Int64?
}

/// What PhotoKit said about one asset, and when that asset last changed.
struct AssetResources: Equatable {
    /// An edited photo gains a resource and a new modification date; comparing the
    /// date is what stops a stale entry serving the pre-edit file list forever.
    let modified: Date?
    let items: [ResourceFacts]
}

/// Remembers `PHAssetResource.assetResources(for:)` for the life of the session.
///
/// That one call is 1.75ms per asset -- measured at 3,504ms per 2,000 assets, against
/// 0ms for `dataSize`, 1ms for filenames and 5ms for building paths -- which is 99.8%
/// of a destination comparison and over a minute on a 37,000-item library. Nothing it
/// returns changes between scans unless the photo is edited, and a session rescans
/// every time an album is picked, a file option is changed or a download finishes. So
/// the first scan pays for it and the rest do not.
///
/// ponytail: entries are never evicted, so a session holds facts for every asset it
/// has looked at -- order 10 MB for a 37,000-asset library, a few short strings each.
/// Ceiling: it grows with the library, not with time. Upgrade path: if that ever
/// matters, drop it to the assets of the current album on a memory warning.
final class ResourceCache: @unchecked Sendable {
    // A cancelled scan can still be walking its loop while the next one starts, and
    // both share this. The lock costs nanoseconds against a 1.75ms miss.
    private let lock = NSLock()
    private var entries: [String: AssetResources] = [:]
    private var hitCount = 0
    private var missCount = 0

    func facts(for asset: PHAsset) -> [ResourceFacts] {
        let id = asset.localIdentifier
        let modified = asset.modificationDate

        lock.lock()
        if let cached = entries[id], cached.modified == modified {
            hitCount += 1
            lock.unlock()
            return cached.items
        }
        lock.unlock()

        // Deliberately outside the lock: this is the expensive call, and two scans
        // racing on the same asset would each do it once rather than one of them
        // holding the lock for 1.75ms per asset. The loser's write is identical.
        let items = PHAssetResource.assetResources(for: asset).map {
            ResourceFacts(type: $0.type,
                          filename: resourceFilename($0),
                          bytes: $0.dataSize.map(Int64.init))
        }

        lock.lock()
        entries[id] = AssetResources(modified: modified, items: items)
        missCount += 1
        lock.unlock()
        return items
    }

    /// For the log line that says whether the cache is earning its keep.
    var tally: (hits: Int, misses: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (hitCount, missCount)
    }
}

/// Every file one asset should produce, given the current options.
/// Shared by the analyzer and the downloader so they can never disagree.
///
/// Under the album layout one resource can produce several files -- one per album the
/// asset belongs to. Each carries the resource's full size even though the downloader
/// hardlinks the copies and pays for the bytes once: a link costs nothing on APFS, but
/// a share that refuses links gets real copies, and a space estimate that assumed links
/// would understate the job on exactly the volume where running out matters.
///
/// Takes the facts rather than the asset so the whole of this is testable without a
/// photo library, and so it cannot tell where they came from.
func plannedFiles(resources: [ResourceFacts],
                  creationDate: Date?,
                  includeUnmodifiedOriginals: Bool,
                  layout: FolderLayout,
                  datePrefix: Bool,
                  albums: AlbumPlacement = AlbumPlacement(),
                  unfiled: UnfiledPlacement = .dateFolders) -> [PlannedFile] {
    planResources(types: resources.map(\.type),
                  includeUnmodifiedOriginals: includeUnmodifiedOriginals)
        .flatMap { planned -> [PlannedFile] in
            let resource = resources[planned.index]
            return relativePaths(creationDate: creationDate,
                                 filename: resource.filename,
                                 role: planned.role,
                                 layout: layout,
                                 datePrefix: datePrefix,
                                 albums: albums,
                                 unfiled: unfiled)
                .map { PlannedFile(path: $0, bytes: resource.bytes) }
        }
}

/// The same, for an asset, through the cache.
func plannedFiles(for asset: PHAsset,
                  includeUnmodifiedOriginals: Bool,
                  layout: FolderLayout,
                  datePrefix: Bool,
                  albums: AlbumPlacement = AlbumPlacement(),
                  unfiled: UnfiledPlacement = .dateFolders,
                  cache: ResourceCache) -> [PlannedFile] {
    plannedFiles(resources: cache.facts(for: asset),
                 creationDate: asset.creationDate,
                 includeUnmodifiedOriginals: includeUnmodifiedOriginals,
                 layout: layout,
                 datePrefix: datePrefix,
                 albums: albums,
                 unfiled: unfiled)
}

/// Space left on the volume holding `url`, and what that volume is called.
///
/// Worth showing: a full library runs to hundreds of gigabytes, and running out
/// mid-run is a real outcome. The name is worth showing with it because the
/// destination is as often a NAS share or a USB disk as it is the startup disk, and a
/// bare "102 GB free" does not say which of them is about to fill up -- or, when the
/// share is the one that is nearly full, why the Mac's own free space looks fine.
func volumeSpace(at url: URL) -> (free: Int64, name: String)? {
    let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                   .volumeLocalizedNameKey])
    guard let free = values?.volumeAvailableCapacityForImportantUsage else { return nil }
    return (free, values?.volumeLocalizedName ?? url.lastPathComponent)
}

/// The space line: how much room is left where the files are going, and -- when the
/// job is known to be bigger than that -- how far short it falls.
///
/// "102 GB free" alone leaves the reader to do the subtraction against a number in a
/// different part of the sentence. A shortfall is the thing they actually need.
/// Returns nil when there is nothing useful to say.
func describeSpace(free: Int64, volume: String, needed: PendingTotal) -> (text: String, short: Bool) {
    let spare = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
    // Only bytes PhotoKit actually reported are compared, so this speaks up when it is
    // certain the run cannot fit and stays quiet when the sizes are still partial. It
    // never claims a run WILL fit: with sizes missing that is not something it can
    // know, and a backup tool guessing in the reassuring direction is the failure that
    // matters.
    guard needed.bytes > free else {
        return ("\(spare) free on \(volume)", false)
    }
    let gap = ByteCountFormatter.string(fromByteCount: needed.bytes - free, countStyle: .file)
    return ("\(gap) short on \(volume) — \(spare) free", true)
}

/// Maps every asset to the albums it belongs to, for Finder tagging and for the
/// album folder layout.
///
/// Built by walking each album once rather than asking per asset: 60-odd album fetches
/// instead of tens of thousands of per-asset queries.
func buildAlbumMembershipIndex() -> [String: AlbumPlacement] {
    var index: [String: AlbumPlacement] = [:]
    PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        .enumerateObjects { collection, _, _ in
            guard let name = collection.localizedTitle, !name.isEmpty else { return }
            let isShared = collection.assetCollectionSubtype == .albumCloudShared
            PHAsset.fetchAssets(in: collection, options: nil)
                .enumerateObjects { asset, _, _ in
                    if isShared {
                        index[asset.localIdentifier, default: AlbumPlacement()].shared.append(name)
                    } else {
                        index[asset.localIdentifier, default: AlbumPlacement()].mine.append(name)
                    }
                }
        }
    return index
}

/// Finder tags for one asset: its favourite status plus every album it appears in.
func finderTags(for asset: PHAsset, albumIndex: [String: AlbumPlacement]) -> [String] {
    var tags = albumIndex[asset.localIdentifier]?.allNames ?? []
    if asset.isFavorite { tags.append("Favorite") }
    return tags
}

/// Burst sets surface as a single representative asset; the remaining frames are real
/// assets that PhotoKit withholds unless asked for. Photos.app hides them the same way,
/// so the grid keeps one tile per burst while a download covers every frame -- silently
/// dropping them would leave gaps in what is meant to be a complete backup.
func expandingBursts(_ assets: [PHAsset]) -> [PHAsset] {
    var out: [PHAsset] = []
    var seen = Set<String>()
    out.reserveCapacity(assets.count)

    for asset in assets {
        if seen.insert(asset.localIdentifier).inserted { out.append(asset) }
        guard asset.representsBurst, let burstID = asset.burstIdentifier else { continue }
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        PHAsset.fetchAssets(withBurstIdentifier: burstID, options: options)
            .enumerateObjects { sibling, _, _ in
                if seen.insert(sibling.localIdentifier).inserted { out.append(sibling) }
            }
    }
    return out
}

/// Append-only record of which asset produced which file, kept at the destination root.
///
/// The filesystem remains the source of truth. This only supplies identity, which
/// filenames cannot: two photos from different devices are both `IMG_0001.HEIC`, and
/// on the same day they collide in the same folder. Without this, the second one is
/// silently skipped as "already downloaded".
///
/// Deleting this file degrades to filename matching rather than breaking, and the
/// photos are plain files in date folders regardless -- nothing requires this app.
struct DownloadLedger {
    static let filename = ".icloudgui-index.tsv"

    /// No rows at all: nothing here has been downloaded by this app before.
    var isEmpty: Bool { pathsByAsset.isEmpty }

    let url: URL
    private(set) var pathsByAsset: [String: [String]] = [:]
    private var pending: [String] = []

    init(destination: URL) {
        url = destination.appendingPathComponent(Self.filename)
        load()
    }

    private mutating func load() {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { continue }
            pathsByAsset[String(parts[0]), default: []].append(String(parts[1]))
        }
    }

    func paths(for assetID: String) -> [String] { pathsByAsset[assetID] ?? [] }

    /// Drops rows whose file is no longer on disk and rewrites the log.
    ///
    /// This is what makes the ledger self-healing: delete a photo from the NAS and its
    /// row disappears, so the asset falls back to filename matching and gets fetched
    /// again. Without it, a stale row would claim forever that the file is present.
    mutating func prune(keeping existing: Set<String>) {
        var kept: [String: [String]] = [:]
        var changed = false
        for (assetID, paths) in pathsByAsset {
            let surviving = paths.filter(existing.contains)
            if surviving.count != paths.count { changed = true }
            if !surviving.isEmpty { kept[assetID] = surviving }
        }
        guard changed else { return }
        pathsByAsset = kept
        let rows = kept.flatMap { id, paths in paths.map { "\(id)\t\($0)" } }
        try? (rows.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Buffered so a NAS does not take a network round trip per photo.
    mutating func record(assetID: String, relativePath: String) {
        pathsByAsset[assetID, default: []].append(relativePath)
        pending.append("\(assetID)\t\(relativePath)")
        if pending.count >= 50 { flush() }
    }

    mutating func flush() {
        guard !pending.isEmpty else { return }
        let blob = pending.joined(separator: "\n") + "\n"
        pending.removeAll(keepingCapacity: true)
        guard let data = blob.data(using: .utf8) else { return }

        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)   // first write creates the file
        }
    }
}

/// Append-only record of what each run did, kept beside the ledger.
///
/// The ledger records successes. Without this, failures live only in `@Published`
/// state and vanish when the app quits — so a run that silently drops forty photos
/// overnight leaves no evidence of which forty. For a backup tool, what did *not* make
/// it matters as much as what did.
///
/// Written unbuffered: a crash mid-run must not take the record of the failures with it.
struct RunLog {
    static let filename = ".icloudgui-log.txt"
    private let url: URL

    init(destination: URL) {
        url = destination.appendingPathComponent(Self.filename)
    }

    /// Built per call rather than held as a shared formatter. ISO8601DateFormatter is
    /// not Sendable, and this is written from whichever thread finished a download; the
    /// allocation is nothing beside the unbuffered file write it accompanies.
    private static var stamp: ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }

    func started(items: Int, options: String) {
        append("RUN START\t\(items) items\t\(options)")
    }

    func failed(filename: String, assetID: String, reason: String) {
        append("FAILED\t\(filename)\t\(assetID)\t\(reason)")
    }

    func finished(_ summary: String) {
        append("RUN END\t\(summary)")
    }

    func note(_ detail: String) {
        append("NOTE\t\(detail)")
    }

    private func append(_ line: String) {
        let row = "\(Self.stamp.string(from: Date()))\t\(line)\n"
        guard let data = row.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
    }
}

// MARK: - Destination scan

enum DestinationScanner {
    /// One bulk enumeration of the destination tree, returning relative paths.
    ///
    /// Deliberately not a `fileExists` per expected file: over SMB that is one network
    /// round trip each, so 40k photos becomes 40k round trips. This is a few directory reads.
    static func scan(root: URL, onProgress: @Sendable (Int) -> Void) -> Set<String> {
        var found: Set<String> = []
        let prefix = root.standardizedFileURL.path.hasSuffix("/")
            ? root.standardizedFileURL.path
            : root.standardizedFileURL.path + "/"

        guard let walker = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return found }

        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else { continue }
            if url.pathExtension == "part" { continue }   // interrupted, not real
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            found.insert(String(path.dropFirst(prefix.count)))
            if found.count % 500 == 0 { onProgress(found.count) }
        }
        onProgress(found.count)
        return found
    }
}

// MARK: - Analysis

/// What one asset still owes the destination.
struct PendingAsset: Equatable {
    var files = 0
    var bytes: Int64 = 0
    var unsized = 0
}

struct IncrementalPlan {
    var completeCount = 0
    var newFileCount = 0
    /// Bytes among the files still to fetch that PhotoKit could size.
    var newBytes: Int64 = 0
    /// Files it could not, so `newBytes` is a floor and not a total.
    var unsizedCount = 0
    /// The same figures split per asset, so a subset -- what the user has actually
    /// selected -- can be totalled without touching PhotoKit or the disk again. The
    /// keys are the same strings as `newAssets`' identifiers, so this costs a
    /// dictionary, not a second copy of 37,000 strings.
    var pending: [String: PendingAsset] = [:]

    var isEmpty: Bool { pending.isEmpty }

    /// True when every missing file reported a size, so `newBytes` is the whole job
    /// rather than a lower bound. Anything shown to the user has to say which it is.
    var isSizeComplete: Bool { unsizedCount == 0 }

    /// Absorbs one worker's slice of the analysis. Order-independent, because the
    /// plan is keyed by asset rather than listed in album order -- nothing downstream
    /// ever wanted the order, only the identifiers and the totals.
    mutating func merge(_ other: IncrementalPlan) {
        completeCount += other.completeCount
        newFileCount += other.newFileCount
        newBytes += other.newBytes
        unsizedCount += other.unsizedCount
        pending.merge(other.pending) { mine, _ in mine }
    }
}

/// Totals for part of a plan. Separate from `IncrementalPlan` because the question
/// "how big is this download" has two answers -- the whole album, and whatever is
/// selected -- and only one of them was ever being shown.
struct PendingTotal: Equatable {
    var assets = 0
    var files = 0
    var bytes: Int64 = 0
    var unsized = 0

    var isEmpty: Bool { assets == 0 }
    var isSizeComplete: Bool { unsized == 0 }
}

/// Totals the assets in `scope`, or the whole plan when `scope` is nil.
///
/// A dictionary lookup per selected asset: selecting one photo out of 37,000 must not
/// mean rescanning anything.
///
/// ponytail: a selected burst representative totals its own frames only, not the
/// siblings a download would also fetch, so a selection of bursts reads low. Ceiling:
/// bursts are a fraction of a percent of a library. Upgrade path: key `pending` by
/// burst identifier as well, and fold the siblings in here.
func pendingTotal(_ plan: IncrementalPlan, scope: Set<String>?) -> PendingTotal {
    guard let scope else {
        return PendingTotal(assets: plan.pending.count, files: plan.newFileCount,
                            bytes: plan.newBytes, unsized: plan.unsizedCount)
    }
    var total = PendingTotal()
    for id in scope {
        guard let owed = plan.pending[id] else { continue }
        total.assets += 1
        total.files += owed.files
        total.bytes += owed.bytes
        total.unsized += owed.unsized
    }
    return total
}

/// The status line under the grid: what is still to fetch, and what is already there.
/// `scope` narrows it to the current selection; nil asks about the whole album.
func describePlan(_ plan: IncrementalPlan, scope: Set<String>?) -> String {
    let total = pendingTotal(plan, scope: scope)
    let considered = scope?.count ?? (plan.pending.count + plan.completeCount)

    if total.isEmpty {
        return scope == nil ? "Everything here is already downloaded."
                            : "Everything selected is already downloaded."
    }

    var text = "\(total.assets.formatted()) new"
    var detail: [String] = []
    if total.files != total.assets { detail.append("\(total.files.formatted()) files") }
    if let size = describeNewBytes(total) { detail.append(size) }
    if !detail.isEmpty { text += " (\(detail.joined(separator: ", ")))" }

    let already = max(0, considered - total.assets)
    if already > 0 { text += " · \(already.formatted()) already downloaded" }
    return text
}

/// How big the remaining download is, in words, or nil when there is nothing to say.
///
/// A free function rather than a method on the view model so the one rule that matters
/// here -- a floor is never presented as a total -- is assertable without a main actor
/// or a photo library.
func describeNewBytes(_ total: PendingTotal) -> String? {
    guard total.bytes > 0 else { return nil }
    let size = ByteCountFormatter.string(fromByteCount: total.bytes, countStyle: .file)
    // "at least" when PhotoKit could not size every file. Presenting a floor as a total
    // is how a disk fills up two hours into a run that said it would fit.
    return total.isSizeComplete ? size : "at least \(size)"
}

/// Files this asset still needs; empty means the destination already has it.
///
/// `recorded` must already be pruned to files that exist, so a non-empty value means
/// the ledger positively identifies this asset's files -- exactly the question a
/// filename cannot answer. Only when the ledger knows nothing do we fall back to
/// matching planned filenames, which cannot distinguish two same-named photos in one
/// day folder. `planned` is an autoclosure so that fallback stays unevaluated on the
/// fast path, where it would cost a PhotoKit query per asset.
///
/// ponytail: one ledger row means the whole asset is done, rather than comparing row
/// count against planned count. Ceiling: under the album layout, adding a photo to a
/// new album after it was downloaded does not mirror it into the new folder -- the
/// asset still has rows, so it reads as complete. Comparing counts instead would
/// re-fetch every asset whose name `uniqueURL` had to disambiguate, every run, because
/// the recorded path no longer matches any planned one. Upgrade path, if it is ever
/// worth it: record the planned path beside the actual one so the two can be compared.
/// Escape hatch today: delete `.icloudgui-index.tsv` and rescan -- filename matching
/// against what is on disk finds the album folders that are missing.
func missingFiles(recorded: [String],
                  planned: @autoclosure () -> [PlannedFile],
                  existing: Set<String>) -> [PlannedFile] {
    guard recorded.isEmpty else { return [] }
    return planned().filter { !existing.contains($0.path) }
}

/// Decides, per asset, whether the destination already holds every file it should produce.
///
/// Ledger entries are exact. Assets with no ledger entry (downloaded by an older build,
/// or by another tool into this layout) fall back to matching planned filenames, which
/// cannot distinguish two same-named photos in one day folder -- the ledger exists to
/// stop that recurring going forward.
/// `onProgress` is called with the number of assets finished *since the last call*,
/// not a running total: the concurrent version below runs several of these at once, and
/// only deltas add up across workers.
func analyzeIncremental(
    assets: [PHAsset],
    existing: Set<String>,
    ledger: DownloadLedger,
    includeUnmodifiedOriginals: Bool,
    layout: FolderLayout,
    datePrefix: Bool,
    albumIndex: [String: AlbumPlacement] = [:],
    unfiled: UnfiledPlacement = .dateFolders,
    cache: ResourceCache,
    onProgress: (Int) -> Void
) -> IncrementalPlan {
    var plan = IncrementalPlan()
    var sinceReport = 0

    for asset in assets {
        if Task.isCancelled { return plan }
        let id = asset.localIdentifier
        let missing = missingFiles(
            recorded: ledger.paths(for: id),
            planned: plannedFiles(for: asset,
                                  includeUnmodifiedOriginals: includeUnmodifiedOriginals,
                                  layout: layout,
                                  datePrefix: datePrefix,
                                  albums: albumIndex[id] ?? AlbumPlacement(),
                                  unfiled: unfiled,
                                  cache: cache),
            existing: existing)

        if missing.isEmpty {
            plan.completeCount += 1
        } else {
            plan.newFileCount += missing.count
            var owed = PendingAsset(files: missing.count)
            for file in missing {
                if let bytes = file.bytes {
                    plan.newBytes += bytes
                    owed.bytes += bytes
                } else {
                    plan.unsizedCount += 1
                    owed.unsized += 1
                }
            }
            plan.pending[id] = owed
        }

        sinceReport += 1
        if sinceReport == 250 { onProgress(250); sinceReport = 0 }
    }
    if sinceReport > 0 { onProgress(sinceReport) }
    return plan
}

// MARK: - View model

/// Tracks what the chosen destination already contains.
@MainActor
final class DestinationModel: ObservableObject {
    @Published var url: URL?
    /// Scanning the destination and working out what is missing. The Download button
    /// waits on this.
    @Published private(set) var isWorking = false
    /// Filling in how big the missing files are, once what is missing is already
    /// known. Downloading is allowed during this: the list is already exact, only the
    /// figures are still arriving.
    @Published private(set) var isSizing = false
    @Published private(set) var statusText = ""
    @Published private(set) var plan: IncrementalPlan?
    @Published private(set) var newAssetIDs: Set<String> = []
    @Published private(set) var existing: Set<String> = []

    private var job: Task<Void, Never>?

    func invalidate() {
        job?.cancel()
        plan = nil
        newAssetIDs = []
        existing = []
        statusText = ""
        isWorking = false
        isSizing = false
    }

    /// Scans the destination, then works out which of `assets` are still missing.
    func refresh(assets: [PHAsset], includeUnmodifiedOriginals: Bool,
                 layout: FolderLayout, datePrefix: Bool,
                 unfiled: UnfiledPlacement = .dateFolders) {
        job?.cancel()
        guard let root = url, !assets.isEmpty else { invalidate(); return }

        isWorking = true
        isSizing = false
        plan = nil
        statusText = "Scanning destination…"

        let total = assets.count
        compared = 0
        // Bound out here so the worker closure holds the cache itself rather than a
        // weak reference to the model it hangs off.
        let cache = self.cache

        // Both long phases report as they go. They used to discard their progress
        // callbacks and show one unchanging line, which on a big library reads as a
        // hang rather than as work -- and was reported as one. Declared out here, each
        // taking its own weak reference, because a closure that runs on the workers
        // cannot capture the enclosing task's `self`.
        let bumpScan: @Sendable (Int) -> Void = { [weak self] files in
            Task { @MainActor in
                self?.statusText = "Scanning destination… \(files.formatted()) files"
            }
        }
        let bumpCompare: @Sendable (Int) -> Void = { [weak self] done in
            Task { @MainActor in self?.advanceCompare(by: done, of: total) }
        }

        job = Task { [weak self] in
            let scanStarted = ContinuousClock.now
            let found = await Task.detached(priority: .userInitiated) {
                DestinationScanner.scan(root: root, onProgress: bumpScan)
            }.value
            Log.since(scanStarted, "destination.scan", items: found.count)
            guard !Task.isCancelled, let self else { return }
            self.existing = found

            // Album folders put an asset's albums in its path, so there is nothing to
            // compare until membership is known. Skipped entirely for the other layouts.
            var albumIndex: [String: AlbumPlacement] = [:]
            if layout.needsAlbumIndex {
                self.statusText = "Indexing albums…"
                albumIndex = await Task.detached(priority: .userInitiated) {
                    buildAlbumMembershipIndex()
                }.value
                guard !Task.isCancelled else { return }
            }
            self.statusText = "Comparing 0 of \(total.formatted())…"

            var ledger = DownloadLedger(destination: root)
            ledger.prune(keeping: found)

            // Nothing at the destination and nothing in the ledger: every asset is
            // new, whatever it is called, so the answer needs no PhotoKit at all.
            // Publishing it here is the difference between the Download button working
            // at once and working a minute later -- measured at 1.75ms per asset for
            // `PHAssetResource.assetResources(for:)` alone, which is 66 seconds of a
            // 37,000-asset library and 99.8% of the comparison. Everything after this
            // point only fills in how big it all is.
            if found.isEmpty, ledger.isEmpty {
                var quick = IncrementalPlan()
                quick.newFileCount = total
                quick.unsizedCount = total
                for asset in assets {
                    // One file each is a floor, and `unsized` keeps it labelled as one:
                    // no figure is shown until the real pass has counted.
                    quick.pending[asset.localIdentifier] = PendingAsset(files: 1, unsized: 1)
                }
                self.plan = quick
                self.newAssetIDs = Set(quick.pending.keys)
                self.isWorking = false
                self.isSizing = true
                self.compared = 0
                self.statusText = "\(total.formatted()) new · measuring…"
            }

            let started = ContinuousClock.now
            let result = await Task.detached(priority: .userInitiated) {
                analyzeIncremental(assets: assets,
                                   existing: found,
                                   ledger: ledger,
                                   includeUnmodifiedOriginals: includeUnmodifiedOriginals,
                                   layout: layout,
                                   datePrefix: datePrefix,
                                   albumIndex: albumIndex,
                                   unfiled: unfiled,
                                   cache: cache,
                                   onProgress: bumpCompare)
            }.value
            Log.since(started, "destination.compare", items: total)
            let tally = cache.tally
            Log.library.notice("resource cache: \(tally.hits, privacy: .public) hits, \(tally.misses, privacy: .public) misses")
            guard !Task.isCancelled else { return }

            self.plan = result
            self.newAssetIDs = Set(result.pending.keys)
            self.statusText = describePlan(result, scope: nil)
            self.isWorking = false
            self.isSizing = false
        }
    }

    /// Assets compared so far in the run in flight.
    private var compared = 0

    /// Kept for the life of the model, not of one scan: that is the whole point.
    private let cache = ResourceCache()

    private func advanceCompare(by done: Int, of total: Int) {
        guard isWorking || isSizing else { return }   // a finished run must not reopen
        compared = min(compared + done, total)
        statusText = isSizing
            ? "\(total.formatted()) new · measuring \(compared.formatted()) of \(total.formatted())…"
            : "Comparing \(compared.formatted()) of \(total.formatted())…"
    }
}
