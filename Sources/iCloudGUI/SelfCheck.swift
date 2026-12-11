import Foundation
import Photos

/// Assert-based check for the pure logic in ResourcePlan.swift.
/// Run with:  ./run.sh --self-check
enum SelfCheck {
    static func run() -> Never {
        // --- Unedited photo: just the original. ---
        check(planResources(types: [.photo], includeUnmodifiedOriginals: false),
              [PlannedResource(index: 0, role: .primary)],
              "plain photo -> primary only")

        // --- Unedited photo, originals requested: no duplicate, original IS primary. ---
        check(planResources(types: [.photo], includeUnmodifiedOriginals: true),
              [PlannedResource(index: 0, role: .primary)],
              "plain photo + originals -> still one file, not two")

        // --- Edited photo: primary must be the rendered version, not the original. ---
        check(planResources(types: [.photo, .fullSizePhoto, .adjustmentData],
                            includeUnmodifiedOriginals: false),
              [PlannedResource(index: 1, role: .primary)],
              "edited photo -> keeps the edit, drops adjustment blob")

        // --- Edited photo, originals requested: both, original suffixed. ---
        check(planResources(types: [.photo, .fullSizePhoto], includeUnmodifiedOriginals: true),
              [PlannedResource(index: 1, role: .primary),
               PlannedResource(index: 0, role: .unmodifiedOriginal)],
              "edited photo + originals -> two files")

        // --- Live Photo: still + motion. ---
        check(planResources(types: [.photo, .pairedVideo], includeUnmodifiedOriginals: false),
              [PlannedResource(index: 0, role: .primary),
               PlannedResource(index: 1, role: .livePhotoVideo)],
              "live photo -> still + paired video")

        // --- Edited Live Photo prefers both full-size halves. ---
        check(planResources(types: [.photo, .pairedVideo, .fullSizePhoto, .fullSizePairedVideo],
                            includeUnmodifiedOriginals: false),
              [PlannedResource(index: 2, role: .primary),
               PlannedResource(index: 3, role: .livePhotoVideo)],
              "edited live photo -> full-size halves")

        // --- RAW+JPEG: never drop the RAW. ---
        check(planResources(types: [.photo, .alternatePhoto], includeUnmodifiedOriginals: false),
              [PlannedResource(index: 0, role: .primary),
               PlannedResource(index: 1, role: .rawAlternate)],
              "raw+jpeg -> keeps both")

        // --- Video. ---
        check(planResources(types: [.video, .fullSizeVideo], includeUnmodifiedOriginals: false),
              [PlannedResource(index: 1, role: .primary)],
              "edited video -> rendered version")

        // --- Filenames ---
        expect(applySuffix("IMG_1.HEIC", "_original") == "IMG_1_original.HEIC", "suffix before ext")
        expect(applySuffix("IMG_1.HEIC", "") == "IMG_1.HEIC", "empty suffix is a no-op")
        expect(applySuffix("noext", "_original") == "noext_original", "suffix with no extension")
        expect(sanitizeFilename("a/b:c.jpg") == "a_b_c.jpg", "path separators stripped")
        expect(sanitizeFilename("../../etc/passwd") == ".._.._etc_passwd", "no directory escape")
        expect(sanitizeFilename("   ") == "unnamed", "blank name replaced")

        let date = Date(timeIntervalSince1970: 1_710_000_000) // 2024-03-09 UTC
        let path = relativePath(creationDate: date, filename: "IMG_1.HEIC",
                                role: .primary, layout: .dateFolders)
        expect(path.hasSuffix("/IMG_1.HEIC"), "path ends with filename")
        expect(path.hasPrefix("2024/2024-03-0"), "path is year/date foldered, got \(path)")
        expect(relativePath(creationDate: nil, filename: "x.jpg",
                            role: .primary, layout: .dateFolders) == "Undated/x.jpg",
               "nil date -> Undated")

        // Year / month: no day folder, month zero-padded so September sorts before October.
        let month = relativePath(creationDate: date, filename: "IMG_1.HEIC",
                                 role: .primary, layout: .monthFolders)
        expect(month == "2024/03/IMG_1.HEIC", "year/month foldered, got \(month)")
        expect(relativePath(creationDate: nil, filename: "x.jpg",
                            role: .primary, layout: .monthFolders) == "Undated/x.jpg",
               "month layout, nil date -> Undated")
        expect(!FolderLayout.monthFolders.needsAlbumIndex, "month layout needs no album index")

        // Flat layout: no folders at all, and the role suffix still applies.
        expect(relativePath(creationDate: date, filename: "IMG_1.HEIC",
                            role: .primary, layout: .flat) == "IMG_1.HEIC",
               "flat layout drops the date folders")
        expect(relativePath(creationDate: nil, filename: "x.jpg",
                            role: .primary, layout: .flat) == "x.jpg",
               "flat layout has no Undated folder")
        expect(relativePath(creationDate: date, filename: "IMG_1.HEIC",
                            role: .unmodifiedOriginal, layout: .flat) == "IMG_1_original.HEIC",
               "flat layout still suffixes the pre-edit original")
        expect(!relativePath(creationDate: date, filename: "a/b.jpg",
                             role: .primary, layout: .flat).contains("/"),
               "flat layout can never introduce a subfolder")

        // --- Collision handling ---
        let root = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["/tmp/x/a.jpg", "/tmp/x/a (2).jpg"]
        let free = uniqueURL(root.appendingPathComponent("a.jpg")) { taken.contains($0.path) }
        expect(free.lastPathComponent == "a (3).jpg", "collides up to a free slot, got \(free.lastPathComponent)")
        let untouched = uniqueURL(root.appendingPathComponent("b.jpg")) { taken.contains($0.path) }
        expect(untouched.lastPathComponent == "b.jpg", "free name is left alone")

        checkDatePrefix()
        checkAlbumLayout()
        checkMirror()
        checkFinderTags()
        checkTimestamps()
        checkIncremental()
        checkScanner()
        checkGrouping()
        checkDownloadGate()
        checkDestinationWritable()
        checkPower()

        print("\nself-check: all \(passed) assertions passed")
        exit(0)
    }

    // MARK: - Date-prefixed filenames

    private static func checkDatePrefix() {
        let date = Date(timeIntervalSince1970: 1_710_000_000)   // 2024-03-09 (local)
        let stamp = { () -> String in
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.locale = Locale(identifier: "en_US_POSIX")
            return f.string(from: date)
        }()

        let dated = relativePath(creationDate: date, filename: "IMG_1.HEIC",
                                 role: .primary, layout: .flat, datePrefix: true)
        expect(dated == "\(stamp) IMG_1.HEIC", "flat + prefix, got \(dated)")

        let foldered = relativePath(creationDate: date, filename: "IMG_1.HEIC",
                                    role: .primary, layout: .dateFolders, datePrefix: true)
        expect(foldered.hasSuffix("/\(stamp) IMG_1.HEIC"),
               "date folders + prefix, got \(foldered)")

        // The real motivation: UUID names become sortable.
        let uuid = relativePath(creationDate: date,
                                filename: "488ECD3E-3C17-467B-B85B-FAFE7461DEE8.mp4",
                                role: .primary, layout: .flat, datePrefix: true)
        expect(uuid.hasPrefix(stamp), "UUID filenames get a readable date in front")

        // Never stamp twice when the name already starts with that date.
        let already = relativePath(creationDate: date, filename: "\(stamp) IMG_1.HEIC",
                                   role: .primary, layout: .flat, datePrefix: true)
        expect(already == "\(stamp) IMG_1.HEIC", "no double stamp, got \(already)")

        // No date to stamp with -> leave the name alone.
        expect(relativePath(creationDate: nil, filename: "x.jpg",
                            role: .primary, layout: .flat, datePrefix: true) == "x.jpg",
               "undated asset keeps its plain name")

        // Off by default -> unchanged.
        expect(relativePath(creationDate: date, filename: "IMG_1.HEIC",
                            role: .primary, layout: .flat) == "IMG_1.HEIC",
               "prefix is opt-in")

        // Suffix and prefix coexist.
        let both = relativePath(creationDate: date, filename: "IMG_1.HEIC",
                                role: .unmodifiedOriginal, layout: .flat, datePrefix: true)
        expect(both == "\(stamp) IMG_1_original.HEIC", "prefix + suffix, got \(both)")
    }

    // MARK: - Album folders

    private static func checkAlbumLayout() {
        let date = Date(timeIntervalSince1970: 1_710_000_000)   // 2024-03-09 (local)
        let paths = { (albums: AlbumPlacement) -> [String] in
            relativePaths(creationDate: date, filename: "IMG_1.HEIC", role: .primary,
                          layout: .albumFolders, albums: albums)
        }

        // The point of the layout: one file per album the photo is in.
        expect(paths(AlbumPlacement(mine: ["Summer Trip"])) == ["Albums/Summer Trip/IMG_1.HEIC"],
               "one album -> one path, got \(paths(AlbumPlacement(mine: ["Summer Trip"])))")
        let two = paths(AlbumPlacement(mine: ["Summer Trip", "Best of 2024"]))
        expect(two == ["Albums/Summer Trip/IMG_1.HEIC", "Albums/Best of 2024/IMG_1.HEIC"],
               "two albums -> two paths in order, got \(two)")

        // Shared albums hold Apple's downscaled copies, so they must never land in the
        // same tree as full-resolution originals.
        let shared = paths(AlbumPlacement(mine: ["Summer Trip"], shared: ["Family"]))
        expect(shared == ["Albums/Summer Trip/IMG_1.HEIC", "Shared Albums/Family/IMG_1.HEIC"],
               "shared albums get their own parent, got \(shared)")
        expect(paths(AlbumPlacement(shared: ["Family"])) == ["Shared Albums/Family/IMG_1.HEIC"],
               "shared-only asset never writes into Albums/")

        // In no album at all: date-foldered either way, never dumped in one directory.
        // By default those folders sit at the top level, so the destination reads as
        // the dated backup it mostly is, with album folders beside it.
        let orphan = paths(AlbumPlacement())
        expect(orphan.count == 1, "no album -> exactly one path, got \(orphan)")
        expect(orphan[0].hasPrefix("2024/2024-03-0"),
               "no album -> date folders at the top level, got \(orphan[0])")
        expect(relativePaths(creationDate: nil, filename: "x.jpg", role: .primary,
                             layout: .albumFolders) == ["Undated/x.jpg"],
               "undated and unalbumed")

        // The other choice: everything no album claimed goes behind one door.
        let tucked = relativePaths(creationDate: date, filename: "IMG_1.HEIC", role: .primary,
                                   layout: .albumFolders, albums: AlbumPlacement(),
                                   unfiled: .ownFolder)
        expect(tucked.count == 1 && tucked[0].hasPrefix("No Album/2024/2024-03-0"),
               "ownFolder -> date folders under No Album, got \(tucked)")
        expect(relativePaths(creationDate: nil, filename: "x.jpg", role: .primary,
                             layout: .albumFolders, unfiled: .ownFolder)
                == ["No Album/Undated/x.jpg"],
               "undated and unalbumed, tucked away")

        // The choice is about photos in NO album. It must never move a photo that is
        // in one -- otherwise changing it would re-file a whole library.
        for placement in [UnfiledPlacement.dateFolders, .ownFolder] {
            let filed = relativePaths(creationDate: date, filename: "IMG_1.HEIC",
                                      role: .primary, layout: .albumFolders,
                                      albums: AlbumPlacement(mine: ["Summer Trip"],
                                                             shared: ["Family"]),
                                      unfiled: placement)
            expect(filed == ["Albums/Summer Trip/IMG_1.HEIC", "Shared Albums/Family/IMG_1.HEIC"],
                   "\(placement.rawValue) leaves albumed photos alone, got \(filed)")
        }

        // And it is inert under the layouts that have no albums to be outside of.
        expect(relativePath(creationDate: date, filename: "IMG_1.HEIC", role: .primary,
                            layout: .dateFolders, unfiled: .ownFolder)
                == relativePath(creationDate: date, filename: "IMG_1.HEIC", role: .primary,
                                layout: .dateFolders),
               "the unfiled choice does nothing outside the album layout")

        // Album titles are user text on its way to disk.
        let slashed = paths(AlbumPlacement(mine: ["Trip 9/12"]))
        expect(slashed == ["Albums/Trip 9_12/IMG_1.HEIC"],
               "a slash in an album name cannot make a subfolder, got \(slashed)")

        // Two albums really can share a title; the same path twice would collide and
        // come back as "IMG_1 (2).HEIC" for no reason.
        expect(paths(AlbumPlacement(mine: ["Trip", "Trip"])).count == 1,
               "duplicate album titles collapse to one path")

        // Role suffix and date prefix survive the layout.
        let suffixed = relativePaths(creationDate: date, filename: "IMG_1.HEIC",
                                     role: .unmodifiedOriginal, layout: .albumFolders,
                                     datePrefix: true,
                                     albums: AlbumPlacement(mine: ["Trip"]))
        expect(suffixed == ["Albums/Trip/2024-03-09 IMG_1_original.HEIC"]
                || suffixed == ["Albums/Trip/2024-03-08 IMG_1_original.HEIC"],
               "prefix and suffix still apply inside an album, got \(suffixed)")

        // The other layouts are unaffected by album membership.
        let busy = AlbumPlacement(mine: ["A", "B"], shared: ["C"])
        expect(relativePaths(creationDate: date, filename: "IMG_1.HEIC", role: .primary,
                             layout: .flat, albums: busy) == ["IMG_1.HEIC"],
               "flat layout ignores albums")
        expect(relativePaths(creationDate: date, filename: "IMG_1.HEIC", role: .primary,
                             layout: .dateFolders, albums: busy).count == 1,
               "date folders ignore albums")
        expect(FolderLayout.albumFolders.needsAlbumIndex, "album layout needs the index")
        expect(!FolderLayout.dateFolders.needsAlbumIndex && !FolderLayout.flat.needsAlbumIndex,
               "the other layouts do not pay for an album index")

        // An asset already in one album folder is complete there and missing elsewhere:
        // what makes "added to an album later" mirror from disk instead of re-downloading.
        let onDisk: Set<String> = ["Albums/Summer Trip/IMG_1.HEIC"]
        let wanted = paths(AlbumPlacement(mine: ["Summer Trip", "Best of 2024"]))
        expect(wanted.filter { !onDisk.contains($0) } == ["Albums/Best of 2024/IMG_1.HEIC"],
               "only the new album folder counts as missing")
    }

    // MARK: - Mirroring one photo into several album folders

    /// The album layout's one expensive claim: a photo in five albums costs one photo's
    /// worth of disk. If this ever quietly becomes five copies, a 200 GB library turns
    /// into a full volume, so it is worth a real file on a real filesystem.
    /// A destination that takes no writes must be caught before a run and its errors
    /// kept out of the gate -- otherwise it reads as a lost connection for hours.
    private static func checkDestinationWritable() {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("icg-writable-\(UUID().uuidString)")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? fm.removeItem(at: root)
        }

        expect(destinationWriteProblem(at: root) == nil, "a writable folder passes")
        expect((try? fm.contentsOfDirectory(atPath: root.path))?.isEmpty == true,
               "the write test leaves nothing behind")

        // A folder the app cannot write to stands in for a drive it cannot write to.
        try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        expect(destinationWriteProblem(at: root) != nil, "an unwritable folder is refused")

        let missing = root.appendingPathComponent("unplugged")
        expect(destinationWriteProblem(at: missing)?.contains("isn't there") == true,
               "a missing folder is named as missing, not as a failed test file")

        expect(describeReadOnly(volume: "Easystore", format: "Windows NT File System (NTFS)")
                   .contains("NTFS"), "an NTFS drive is named as one")
        expect(!describeReadOnly(volume: "Card", format: "MS-DOS (FAT32)").contains("NTFS"),
               "a read-only drive that is not NTFS is not blamed on NTFS")

        let readOnly = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteVolumeReadOnlyError)
        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let wrapped = NSError(domain: "PHPhotosErrorDomain", code: -1,
                              userInfo: [NSUnderlyingErrorKey: readOnly])
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        expect(isDestinationError(readOnly), "read-only volume is a destination error")
        expect(isDestinationError(full), "disk full is a destination error")
        expect(isDestinationError(wrapped), "a wrapped write error is still one")
        expect(!isDestinationError(offline), "being offline is not -- that one waits")
    }

    private static func checkMirror() {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("icg-mirror-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        let source = root.appendingPathComponent("Albums/Trip/IMG_1.HEIC")
        try? fm.createDirectory(at: source.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        fm.createFile(atPath: source.path, contents: Data("photo".utf8))

        // Second album folder does not exist yet -- mirroring has to create it.
        let target = root.appendingPathComponent("Albums/Best of 2024/IMG_1.HEIC")
        guard let result = try? Downloader.mirror(source, to: target, root: root,
                                                  creationDate: nil, tags: []) else {
            expect(false, "mirror into a new album folder succeeds")
            return
        }

        expect(result.relativePath == "Albums/Best of 2024/IMG_1.HEIC",
               "mirror records the path the ledger needs, got \(result.relativePath)")
        expect(fm.contents(atPath: target.path) == Data("photo".utf8),
               "the mirrored file holds the photo")

        let inode = { (url: URL) -> Int? in
            (try? fm.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? Int
        }
        expect(inode(source) != nil && inode(source) == inode(target),
               "hardlinked on this volume, so the bytes are stored once")
        expect(result.bytes == 0, "a link wrote no bytes, so it adds none to the run total")

        // Deleting one name must leave the other photo intact -- the reason these are
        // links rather than a single file with aliases pointing at it.
        try? fm.removeItem(at: source)
        expect(fm.contents(atPath: target.path) == Data("photo".utf8),
               "removing one album's copy leaves the other readable")
    }

    // MARK: - Finder tags

    private static func checkFinderTags() {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("icg-tags-\(UUID().uuidString).jpg")
        fm.createFile(atPath: url.path, contents: Data("x".utf8))
        defer { try? fm.removeItem(at: url) }

        applyFinderTags(to: url, tags: ["Summer Trip", "Favorite", "Summer Trip"])
        let read = (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames
        expect(read?.sorted() == ["Favorite", "Summer Trip"],
               "tags written and de-duplicated, got \(read ?? [])")

        // Finder reads them from this attribute -- confirm it is really there.
        let size = getxattr(url.path, "com.apple.metadata:_kMDItemUserTags", nil, 0, 0, 0)
        expect(size > 0, "the extended attribute Finder reads exists")

        // No tags must not clear or touch anything.
        applyFinderTags(to: url, tags: [])
        let after = (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames
        expect(after?.sorted() == ["Favorite", "Summer Trip"],
               "an empty tag list is a no-op, not a wipe")
    }

    // MARK: - File timestamps

    private static func checkTimestamps() {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("icg-stamp-\(UUID().uuidString).jpg")
        fm.createFile(atPath: url.path, contents: Data("x".utf8))
        defer { try? fm.removeItem(at: url) }

        let taken = Date(timeIntervalSince1970: 1_592_920_000)   // 2020-06-23
        applyTimestamps(to: url, creationDate: taken)

        let attrs = try? fm.attributesOfItem(atPath: url.path)
        let mtime = attrs?[.modificationDate] as? Date
        let ctime = attrs?[.creationDate] as? Date
        expect(abs((mtime?.timeIntervalSince1970 ?? 0) - taken.timeIntervalSince1970) < 1,
               "modification date is the capture date, not the download time")
        expect(abs((ctime?.timeIntervalSince1970 ?? 0) - taken.timeIntervalSince1970) < 1,
               "creation date is the capture date")

        // An asset with no date must leave the file alone rather than stamp 1970.
        let before = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        applyTimestamps(to: url, creationDate: nil)
        let after = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        expect(before == after, "a nil capture date leaves timestamps untouched")
    }

    // MARK: - Incremental download

    /// Shorthand so the assertions below stay about the ledger rule rather than about
    /// constructing `PlannedFile`. Sizes do not enter into that rule, hence nil.
    private static func planned(_ paths: String...) -> [PlannedFile] {
        paths.map { PlannedFile(path: $0, bytes: nil) }
    }

    private static func checkIncremental() {
        let existing: Set<String> = ["2024/2024-03-15/IMG_1.HEIC"]

        // Ledger knows the asset -> nothing to do, and `planned` is never evaluated.
        var plannedWasCalled = false
        let done = missingFiles(recorded: ["2024/2024-03-15/IMG_1.HEIC"],
                                planned: { plannedWasCalled = true; return planned("x") }(),
                                existing: existing)
        expect(done.isEmpty, "ledger hit -> nothing missing")
        expect(!plannedWasCalled, "fast path must not query PhotoKit")

        // No ledger entry, file already there -> treat as done (legacy fallback).
        expect(missingFiles(recorded: [],
                            planned: planned("2024/2024-03-15/IMG_1.HEIC"),
                            existing: existing).isEmpty,
               "fallback matches an existing filename")

        // No ledger entry, file absent -> needs download.
        expect(missingFiles(recorded: [],
                            planned: planned("2024/2024-03-15/IMG_9.HEIC"),
                            existing: existing).map(\.path) == ["2024/2024-03-15/IMG_9.HEIC"],
               "fallback reports a genuinely missing file")

        // THE COLLISION CASE. Two different photos, both named IMG_1.HEIC, same day.
        // Filename matching alone says the second is already downloaded -- it is not.
        let bothOnDisk: Set<String> = ["2024/2024-03-15/IMG_1.HEIC",
                                       "2024/2024-03-15/IMG_1 (2).HEIC"]
        expect(missingFiles(recorded: [], planned: planned("2024/2024-03-15/IMG_1.HEIC"),
                            existing: bothOnDisk).isEmpty,
               "without a ledger, photo B is wrongly considered present")
        expect(missingFiles(recorded: ["2024/2024-03-15/IMG_1 (2).HEIC"],
                            planned: planned("2024/2024-03-15/IMG_1.HEIC"),
                            existing: bothOnDisk).isEmpty,
               "with a ledger, photo B is correctly matched to its own file")

        // The premise the first-run shortcut rests on: with nothing at the destination
        // and no ledger, no filename can match, so every asset is new and the 1.75ms
        // per asset that `plannedFiles` costs buys nothing but the size estimate.
        expect(missingFiles(recorded: [], planned: planned("a.jpg", "b.jpg"),
                            existing: []).count == 2,
               "an empty destination is missing everything, whatever the names are")
        expect(!missingFiles(recorded: [], planned: planned("Albums/T/a.jpg"),
                             existing: []).isEmpty,
               "the same holds for album paths")

        checkPlannedFromFacts()
        checkAlbumIncremental()
        checkLedgerRoundTrip()
        checkRunLog()
        checkPlanSizes()
    }

    /// The plan is now built from remembered facts rather than a live PhotoKit query,
    /// so the facts have to produce exactly what the query did. This is the join
    /// between the cache and everything downstream of it.
    private static func checkPlannedFromFacts() {
        let date = Date(timeIntervalSince1970: 1_710_000_000)
        let live = [ResourceFacts(type: .photo, filename: "IMG_1.HEIC", bytes: 4_000_000),
                    ResourceFacts(type: .pairedVideo, filename: "IMG_1.MOV", bytes: 8_000_000)]

        let flat = plannedFiles(resources: live, creationDate: date,
                                includeUnmodifiedOriginals: false, layout: .flat,
                                datePrefix: false)
        expect(flat.map(\.path) == ["IMG_1.HEIC", "IMG_1.MOV"],
               "a Live Photo plans both halves, got \(flat.map(\.path))")
        expect(flat.map(\.bytes) == [4_000_000, 8_000_000],
               "each half carries its own size, got \(flat.map(\.bytes))")

        // Album fan-out: every album gets the file, and the estimate counts each one.
        let two = plannedFiles(resources: live, creationDate: date,
                               includeUnmodifiedOriginals: false, layout: .albumFolders,
                               datePrefix: false,
                               albums: AlbumPlacement(mine: ["Trip"], shared: ["Family"]))
        expect(two.count == 4, "two resources in two albums is four files, got \(two.count)")
        expect(two.map(\.path) == ["Albums/Trip/IMG_1.HEIC", "Shared Albums/Family/IMG_1.HEIC",
                                   "Albums/Trip/IMG_1.MOV", "Shared Albums/Family/IMG_1.MOV"],
               "each resource lands in each album, got \(two.map(\.path))")
        expect(two.reduce(0) { $0 + ($1.bytes ?? 0) } == 24_000_000,
               "the estimate counts every copy, because a share that refuses links gets real ones")

        // A resource PhotoKit could not size stays unsized all the way through.
        let unsized = plannedFiles(resources: [ResourceFacts(type: .photo, filename: "x.HEIC", bytes: nil)],
                                   creationDate: date, includeUnmodifiedOriginals: false,
                                   layout: .flat, datePrefix: false)
        expect(unsized.first?.bytes == nil, "an unknown size is not quietly turned into zero")

        // Edited photo plus originals: the pre-edit file keeps its own name and size.
        let edited = [ResourceFacts(type: .photo, filename: "IMG_2.HEIC", bytes: 3_000_000),
                      ResourceFacts(type: .fullSizePhoto, filename: "IMG_2.HEIC", bytes: 5_000_000)]
        let both = plannedFiles(resources: edited, creationDate: date,
                                includeUnmodifiedOriginals: true, layout: .flat, datePrefix: false)
        expect(both.map(\.path) == ["IMG_2.HEIC", "IMG_2_original.HEIC"],
               "the edit keeps the plain name and the original is suffixed, got \(both.map(\.path))")
        expect(both.map(\.bytes) == [5_000_000, 3_000_000],
               "the rendered edit and the original carry their own sizes, got \(both.map(\.bytes))")

        // Nothing to plan from nothing.
        expect(plannedFiles(resources: [], creationDate: date, includeUnmodifiedOriginals: true,
                            layout: .dateFolders, datePrefix: true).isEmpty,
               "an asset with no resources plans no files")
    }

    /// Album folders and "already downloaded" have to agree, or pointing the app at a
    /// destination it filled itself would re-fetch the whole library.
    private static func checkAlbumIncremental() {
        let onDisk: Set<String> = ["Albums/Summer Trip/IMG_1.HEIC",
                                   "Shared Albums/Family/IMG_2.HEIC",
                                   "No Album/2024/2024-03-15/IMG_3.HEIC"]

        // The destination scan returns these paths, and the ledger records them, so a
        // second run over the same folder finds everything present.
        for path in onDisk {
            expect(missingFiles(recorded: [], planned: planned(path), existing: onDisk).isEmpty,
                   "\(path) reads as already downloaded")
            expect(missingFiles(recorded: [path], planned: planned("ignored"),
                                existing: onDisk).isEmpty,
                   "\(path) in the ledger reads as already downloaded")
        }

        // A photo in two albums: one folder filled, one not. Without a ledger entry --
        // the state after deleting the index -- only the empty folder is missing, which
        // is what lets the downloader hardlink it from the copy already on disk instead
        // of fetching it again.
        let twoAlbums = planned("Albums/Summer Trip/IMG_1.HEIC", "Albums/Best of 2024/IMG_1.HEIC")
        expect(missingFiles(recorded: [], planned: twoAlbums, existing: onDisk).map(\.path)
                == ["Albums/Best of 2024/IMG_1.HEIC"],
               "only the album folder that is empty counts as missing")

        // Same photo, same name, different albums: the paths differ by folder alone, so
        // nothing here may collapse them into one.
        expect(twoAlbums.count == 2, "one photo in two albums is two planned files")

        // A library downloaded as date folders, then switched to album folders: the
        // date-foldered copies do not match any album path, so everything is missing.
        // Expensive but correct -- and the reason switching layout is documented as
        // affecting new downloads only.
        let dateFoldered: Set<String> = ["2024/2024-03-15/IMG_1.HEIC"]
        expect(missingFiles(recorded: [], planned: planned("Albums/Summer Trip/IMG_1.HEIC"),
                            existing: dateFoldered).count == 1,
               "a date-foldered copy does not satisfy an album path")
        // ...unless the ledger still has the asset, which is the normal case and why
        // switching layout does not silently re-download a 200 GB library.
        expect(missingFiles(recorded: ["2024/2024-03-15/IMG_1.HEIC"],
                            planned: planned("Albums/Summer Trip/IMG_1.HEIC"),
                            existing: dateFoldered).isEmpty,
               "the ledger keeps a layout switch from re-fetching everything")
    }

    /// `PHAssetResource.dataSize` is nil until a resource is local, which for an
    /// iCloud-only library is most of them. What must never happen is a partial total
    /// presented as a whole one, so that is what these assert.
    private static func checkPlanSizes() {
        let sized = PendingTotal(assets: 1, files: 1, bytes: 3_000_000_000)
        expect(sized.isSizeComplete, "no unsized files -> the total is the total")
        expect(describeNewBytes(sized) == "3 GB", "a complete total reads plainly, got \(describeNewBytes(sized) ?? "nil")")

        var partial = sized
        partial.unsized = 1
        expect(!partial.isSizeComplete, "one unsized file makes the total a floor")
        expect(describeNewBytes(partial)?.hasPrefix("at least ") == true,
               "a floor must say so, got \(describeNewBytes(partial) ?? "nil")")

        // Nothing to fetch, or nothing PhotoKit could size: say nothing rather than 0 bytes.
        expect(describeNewBytes(PendingTotal()) == nil, "an empty total has no size to show")
        expect(describeNewBytes(PendingTotal(assets: 12, files: 12, unsized: 12)) == nil,
               "every size unknown -> no figure at all, not \"at least 0 bytes\"")

        checkSelectionTotals()
        checkSpaceLine()
    }

    /// The space line has one rule that matters: it may say a run will NOT fit, and it
    /// may say how much room is left, but it must never say a run WILL fit -- with any
    /// size unknown, that is not something it can know.
    private static func checkSpaceLine() {
        let free: Int64 = 100_000_000_000   // 100 GB

        let fits = describeSpace(free: free, volume: "NAS",
                                 needed: PendingTotal(assets: 1, files: 1, bytes: 4_000_000))
        expect(!fits.short, "4 MB into 100 GB is not short")
        expect(fits.text == "100 GB free on NAS", "says where the space is, got \(fits.text)")

        let short = describeSpace(free: free, volume: "Backup USB",
                                  needed: PendingTotal(assets: 9, files: 9, bytes: 150_000_000_000))
        expect(short.short, "150 GB into 100 GB is short")
        expect(short.text == "50 GB short on Backup USB — 100 GB free",
               "a shortfall is stated as a shortfall, got \(short.text)")

        // Sizes unknown: nothing to compare, so it must not warn and must not reassure.
        let unknown = describeSpace(free: free, volume: "NAS",
                                    needed: PendingTotal(assets: 40_000, files: 40_000, unsized: 40_000))
        expect(!unknown.short, "unknown sizes cannot prove a shortfall")
        expect(!unknown.text.contains("short") && !unknown.text.contains("fit"),
               "unknown sizes promise nothing, got \(unknown.text)")

        // A floor that already exceeds the volume is still a real shortfall.
        let floorShort = describeSpace(free: free, volume: "NAS",
                                       needed: PendingTotal(assets: 3, files: 3,
                                                            bytes: 200_000_000_000, unsized: 1))
        expect(floorShort.short, "a floor bigger than the disk is a certain shortfall")

        // The volume name is what tells a NAS apart from the startup disk.
        expect(describeSpace(free: free, volume: "Photos NAS",
                             needed: PendingTotal()).text.contains("Photos NAS"),
               "the volume is always named")
    }

    /// Selecting one photo has to change the figure the status bar shows and the
    /// figure the "not enough space" warning compares against. It did neither: both
    /// read the whole album's total, so one photo reported 311 GB and "not enough".
    private static func checkSelectionTotals() {
        var plan = IncrementalPlan()
        plan.newFileCount = 4
        plan.newBytes = 1_000_000_000
        plan.completeCount = 1
        plan.pending = [
            "a": PendingAsset(files: 1, bytes: 4_000_000),
            "b": PendingAsset(files: 1, bytes: 996_000_000),
            "c": PendingAsset(files: 2, bytes: 0, unsized: 2),
        ]

        let whole = pendingTotal(plan, scope: nil)
        expect(whole.bytes == 1_000_000_000 && whole.files == 4,
               "no scope -> the plan's own totals")

        let one = pendingTotal(plan, scope: ["a"])
        expect(one.assets == 1 && one.files == 1 && one.bytes == 4_000_000,
               "one selected photo totals only that photo, got \(one)")
        expect(one.isSizeComplete, "a sized selection is a total, not a floor")

        // The space warning compares this against free bytes, so the selection's figure
        // is what decides whether "not enough" appears.
        expect(pendingTotal(plan, scope: ["a", "b"]).bytes == 1_000_000_000,
               "two selected photos add up")
        expect(pendingTotal(plan, scope: ["c"]).isSizeComplete == false,
               "a selection whose sizes are unknown stays a floor")

        // Selecting something already downloaded owes nothing at all.
        expect(pendingTotal(plan, scope: ["already-have-this"]).isEmpty,
               "an asset with nothing pending contributes nothing")

        // And the line the user reads.
        expect(describePlan(plan, scope: ["a"]) == "1 new (4 MB)",
               "one photo reads as one photo, got \(describePlan(plan, scope: ["a"]))")
        expect(describePlan(plan, scope: ["a", "already-have-this"])
                == "1 new (4 MB) · 1 already downloaded",
               "a mixed selection says both halves, got \(describePlan(plan, scope: ["a", "already-have-this"]))")
        expect(describePlan(plan, scope: ["already-have-this"])
                == "Everything selected is already downloaded.",
               "selecting only downloaded photos says so about the selection, not the album")
        expect(describePlan(plan, scope: nil).hasPrefix("3 new (4 files"),
               "no selection still describes the whole album, got \(describePlan(plan, scope: nil))")
    }

    private static func checkLedgerRoundTrip() {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("icloudgui-selfcheck-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var ledger = DownloadLedger(destination: dir)
        expect(ledger.paths(for: "A").isEmpty, "fresh ledger is empty")
        ledger.record(assetID: "A", relativePath: "2024/2024-03-15/IMG_1.HEIC")
        ledger.record(assetID: "A", relativePath: "2024/2024-03-15/IMG_1.MOV")   // live photo
        ledger.record(assetID: "B", relativePath: "2024/2024-03-15/IMG_1 (2).HEIC")
        ledger.flush()

        let reloaded = DownloadLedger(destination: dir)
        expect(reloaded.paths(for: "A").count == 2, "both halves of a Live Photo survive a reload")
        expect(reloaded.paths(for: "B") == ["2024/2024-03-15/IMG_1 (2).HEIC"],
               "the disambiguated path is what gets recorded")

        // Pruning: pretend B's file was deleted from the NAS.
        var pruned = DownloadLedger(destination: dir)
        pruned.prune(keeping: ["2024/2024-03-15/IMG_1.HEIC", "2024/2024-03-15/IMG_1.MOV"])
        expect(pruned.paths(for: "B").isEmpty, "row for a deleted file is dropped")
        expect(pruned.paths(for: "A").count == 2, "rows for surviving files are kept")
        expect(DownloadLedger(destination: dir).paths(for: "B").isEmpty,
               "prune is persisted, not just in memory")
        expect(missingFiles(recorded: pruned.paths(for: "B"),
                            planned: planned("2024/2024-03-15/IMG_1 (2).HEIC"),
                            existing: ["2024/2024-03-15/IMG_1.HEIC"])
               .map(\.path) == ["2024/2024-03-15/IMG_1 (2).HEIC"],
               "a deleted photo is re-fetched after pruning")
    }

    private static func checkRunLog() {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("icg-log-\(UUID().uuidString)")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let log = RunLog(destination: dir)
        log.started(items: 1200, options: "dateFolders tags")
        log.failed(filename: "IMG_1.HEIC", assetID: "ABC-123", reason: "Network unavailable")
        log.failed(filename: "IMG_2.MOV", assetID: "DEF-456", reason: "Timed out")
        log.finished("Downloaded 1198 items · 2 failed.")

        let text = (try? String(contentsOf: dir.appendingPathComponent(RunLog.filename),
                                encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n")
        expect(lines.count == 4, "one line per event, got \(lines.count)")
        expect(text.contains("RUN START"), "run start recorded")
        expect(text.contains("RUN END"), "run end recorded")

        // The point of the file: which items failed, and why, survives quitting.
        expect(text.contains("IMG_1.HEIC") && text.contains("Network unavailable"),
               "failed filename and reason are both recorded")
        expect(text.contains("ABC-123"),
               "the asset identifier is recorded, so a failure can be traced back")
        expect(lines.filter { $0.contains("FAILED") }.count == 2, "both failures recorded")

        // Appends across runs rather than truncating -- history matters for a backup.
        RunLog(destination: dir).started(items: 5, options: "flat")
        let after = (try? String(contentsOf: dir.appendingPathComponent(RunLog.filename),
                                 encoding: .utf8)) ?? ""
        expect(after.split(separator: "\n").count == 5,
               "a second run appends rather than truncating")
        expect(after.contains("IMG_1.HEIC"), "earlier failures are not lost")
    }

    // MARK: - Destination scanner

    private static func checkScanner() {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("icloudgui-scan-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        func make(_ relative: String) {
            let url = root.appendingPathComponent(relative)
            try? fm.createDirectory(at: url.deletingLastPathComponent(),
                                    withIntermediateDirectories: true)
            fm.createFile(atPath: url.path, contents: Data("x".utf8))
        }
        make("2024/2024-03-15/IMG_1.HEIC")
        make("2024/2024-03-15/IMG_1.MOV")
        make("2023/2023-01-02/IMG_9.JPG")
        make("2024/2024-03-15/IMG_2.HEIC.part")   // interrupted -- must not count
        make(".icloudgui-index.tsv")              // our own ledger -- hidden, skipped

        let found = DestinationScanner.scan(root: root) { _ in }

        expect(found.contains("2024/2024-03-15/IMG_1.HEIC"), "finds a nested file by relative path")
        expect(found.contains("2023/2023-01-02/IMG_9.JPG"), "finds files in other year folders")
        expect(found.count == 3, "counts exactly the 3 real files, got \(found.count): \(found.sorted())")
        expect(!found.contains { $0.hasSuffix(".part") }, "a .part file is never treated as present")
        expect(!found.contains { $0.hasPrefix(".") }, "hidden files are skipped")

        // Paths must be relative -- an absolute path here would break every ledger lookup.
        expect(!found.contains { $0.hasPrefix("/") }, "paths are relative, not absolute")

        // A trailing slash on the root must not shift the prefix math.
        let withSlash = DestinationScanner.scan(
            root: URL(fileURLWithPath: root.path + "/")) { _ in }
        expect(withSlash == found, "trailing slash on root gives identical results")

        expect(DestinationScanner.scan(
            root: root.appendingPathComponent("does-not-exist")) { _ in }.isEmpty,
            "missing destination scans to empty rather than crashing")
    }

    // MARK: - Date grouping

    private static func checkGrouping() {
        func date(_ s: String) -> Date {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = .current
            return f.date(from: s)!
        }

        expect(groupKey(date("2024-03-05"), .day) == "2024-03-05", "day key is zero padded")
        expect(groupKey(date("2024-03-05"), .month) == "2024-03", "month key")
        expect(groupKey(date("2024-03-05"), .year) == "2024", "year key")
        expect(groupKey(nil, .day).isEmpty, "undated key is empty")

        let dates: [Date?] = [date("2024-03-05"), date("2024-03-05"),
                              date("2024-03-04"), date("2024-01-09"), nil]

        let byDay = groupConsecutive(dates: dates, grouping: .day)
        expect(byDay.count == 4, "four distinct days, got \(byDay.count)")
        expect(byDay[0].range == 0..<2, "the two same-day photos group together")
        expect(byDay[3].range == 4..<5, "undated lands in its own group")

        let byMonth = groupConsecutive(dates: dates, grouping: .month)
        expect(byMonth.count == 3, "March, January, undated -> 3, got \(byMonth.count)")
        expect(byMonth[0].range == 0..<3, "all of March collapses into one run")

        let byYear = groupConsecutive(dates: dates, grouping: .year)
        expect(byYear.count == 2, "2024 + undated, got \(byYear.count)")
        expect(byYear[0].range == 0..<4, "the whole year is one run")

        expect(groupConsecutive(dates: [], grouping: .day).isEmpty, "empty input is safe")
        expect(groupLabel(nil, .day) == "Undated", "nil date labels as Undated")
        expect(groupLabel(date("2024-03-05"), .year) == "2024", "year label")

        // Grouping must never lose or duplicate an asset.
        let covered = byDay.reduce(0) { $0 + $1.range.count }
        expect(covered == dates.count, "day groups cover every asset exactly once")

        checkAlbumFilter()
        checkVersionCompare()
    }

    // MARK: - Sidebar filter

    private static func checkAlbumFilter() {
        func album(_ title: String) -> Album {
            Album(id: title, title: title, count: 1, symbol: "", collection: nil)
        }
        let groups = [
            AlbumGroup(id: "library", title: "Library", albums: [album("All Photos")]),
            AlbumGroup(id: "mine", title: "My Albums",
                       albums: [album("Beach"), album("Beach Trip"), album("Garden")]),
        ]

        expect(filterAlbums(groups, matching: "").count == 2, "empty query filters nothing")
        expect(filterAlbums(groups, matching: "   ").count == 2,
               "whitespace-only query filters nothing")

        let beach = filterAlbums(groups, matching: "beach")
        // The Library section matched nothing, so it must not survive as a bare heading.
        expect(beach.count == 1, "sections with no match are dropped")
        expect(beach.first?.albums.map(\.title) == ["Beach", "Beach Trip"],
               "case-insensitive substring match, order preserved")

        expect(filterAlbums(groups, matching: "  Garden ").first?.albums.count == 1,
               "query is trimmed before matching")
        expect(filterAlbums(groups, matching: "zzz").isEmpty, "no matches yields no sections")
    }

    // MARK: - Update check

    private static func checkVersionCompare() {
        expect(Updates.normalise("v1.2") == "1.2", "leading v is stripped from a tag")
        expect(Updates.normalise(" 1.2 ") == "1.2", "surrounding whitespace is stripped")

        expect(Updates.isNewer("v1.3", than: "1.2"), "1.3 is newer than 1.2")
        expect(!Updates.isNewer("v1.2", than: "1.2"), "the same version is not newer")
        expect(!Updates.isNewer("v1.1", than: "1.2"), "an older tag is not newer")

        // The comparison a plain string compare gets backwards, and the reason this is
        // worth asserting at all: it only starts mattering at the tenth release.
        expect(Updates.isNewer("v1.10", than: "1.9"), "1.10 is newer than 1.9")
        expect(!Updates.isNewer("v1.9", than: "1.10"), "1.9 is not newer than 1.10")
        expect(Updates.isNewer("v2.0", than: "1.99"), "2.0 is newer than 1.99")

        // A local build ahead of the published release must not be told to downgrade.
        expect(!Updates.isNewer("v1.2", than: "1.3"), "a dev build ahead of release is up to date")

        checkReleasePage()
        checkUpdateSchedule()
        checkHighlights()
    }

    private static func checkUpdateSchedule() {
        let now = Date()
        let day: TimeInterval = 24 * 60 * 60
        expect(Updates.isDue(last: nil, now: now), "never checked is due")
        expect(!Updates.isDue(last: now.addingTimeInterval(-6 * day), now: now), "six days ago is not due")
        expect(Updates.isDue(last: now.addingTimeInterval(-7 * day), now: now), "a week ago is due")
        expect(Updates.isDue(last: now.addingTimeInterval(day), now: now),
               "a last check in the future (clock moved back) does not mute it forever")
    }

    private static func checkHighlights() {
        let body = """
            **Year / month folders.**

            - **A new layout, Year / month folders**, files photos as `2026/12/x.HEIC`: a
              folder per year.

            **A drive the Mac cannot write to is caught before the run.**
            - **Download checks the destination first.** A drive bought for Windows...
            """
        expect(Updates.highlights(body) == ["Year / month folders.",
                                            "A drive the Mac cannot write to is caught before the run."],
               "only whole-line bold headlines are taken, not bold list items")
        expect(Updates.highlights(nil).isEmpty, "a release with no body has no highlights")
        expect(Updates.highlights("****\n** **").isEmpty, "empty bold markers are not headlines")
    }

    /// The release URL goes to `NSWorkspace.shared.open`, so what it accepts is a
    /// security boundary rather than a parsing nicety. Asserted because a guard that
    /// quietly stops guarding looks exactly like one that works.
    private static func checkReleasePage() {
        expect(Updates.releasePage("https://github.com/DR-Tech-Ventures/icloud-gui/releases/tag/v1.3.2") != nil,
               "a real GitHub release URL is accepted")
        expect(Updates.releasePage("https://GitHub.com/x/y/releases") != nil,
               "host comparison ignores case")

        expect(Updates.releasePage("http://github.com/x/y/releases") == nil,
               "plain http is refused")
        expect(Updates.releasePage("file:///Applications/Calculator.app") == nil,
               "a file URL cannot be launched")
        expect(Updates.releasePage("https://github.com.evil.example/x") == nil,
               "a lookalike host is not github.com")
        expect(Updates.releasePage("https://evil.example/github.com/x") == nil,
               "github.com in the path does not make it the host")
        expect(Updates.releasePage("") == nil, "an empty string is refused")
    }

    // MARK: - Power

    /// Asserted off crafted IOKit dictionaries because the alternative is unplugging a
    /// laptop, and because the case that matters most cannot be reproduced on one at
    /// all: a desktop, which reports no battery and must never be warned about running
    /// on one.
    private static func checkPower() {
        func source(_ pairs: [String: Any]) -> [String: Any] {
            pairs.merging([kIOPSTypeKey: kIOPSInternalBatteryType,
                           kIOPSIsPresentKey: true]) { mine, _ in mine }
        }
        let onBattery = source([kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
                                kIOPSCurrentCapacityKey: 54,
                                kIOPSMaxCapacityKey: 100,
                                kIOPSTimeToEmptyKey: 130])

        expect(powerState(sources: []) == .wired,
               "a Mac with no battery is never on battery")
        expect(powerState(sources: [source([kIOPSTypeKey: "UPS",
                                            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue])])
                   == .wired,
               "something that is not the internal battery is not the internal battery")
        expect(powerState(sources: [source([kIOPSPowerSourceStateKey: kIOPSACPowerValue,
                                            kIOPSCurrentCapacityKey: 54])]) == .wired,
               "a laptop on the adapter is wired")
        expect(powerState(sources: [source([kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
                                            kIOPSIsPresentKey: false])]) == .wired,
               "a battery that is not present is not a battery")

        expect(powerState(sources: [onBattery]) == .battery(percent: 54, minutesRemaining: 130),
               "a discharging laptop reports its charge and the time left")
        // IOKit says -1 while it works the figure out, which it does every time the
        // load changes sharply -- which is exactly what starting a download is.
        var calculating = onBattery
        calculating[kIOPSTimeToEmptyKey] = -1
        expect(powerState(sources: [calculating]) == .battery(percent: 54, minutesRemaining: nil),
               "an unknown time remaining is unknown, not zero")

        // Capacity is a percentage on every Mac seen so far, but the pair is what the
        // API documents, and dividing by the wrong one of them silently reads 2400%.
        expect(powerState(sources: [source([kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
                                            kIOPSCurrentCapacityKey: 2400,
                                            kIOPSMaxCapacityKey: 4800])])
                   == .battery(percent: 50, minutesRemaining: nil),
               "charge is a fraction of capacity, not a raw figure")
        expect(powerState(sources: [source([kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
                                            kIOPSCurrentCapacityKey: 10,
                                            kIOPSMaxCapacityKey: 0])])
                   == .battery(percent: 0, minutesRemaining: nil),
               "a nonsense capacity does not divide by zero")

        // Orange is for a run that is going to be cut short, not for being unplugged.
        expect(!PowerState.wired.isPressing, "being plugged in is never pressing")
        expect(!PowerState.battery(percent: 80, minutesRemaining: 240).isPressing,
               "four hours of charge is not pressing")
        expect(PowerState.battery(percent: 80, minutesRemaining: 55).isPressing,
               "under an hour of charge is pressing even at 80%")
        expect(PowerState.battery(percent: 15, minutesRemaining: nil).isPressing,
               "a nearly flat battery is pressing with no estimate at all")

        expect(PowerState.battery(percent: 54, minutesRemaining: 130).shortLine
                   == "on battery · 54% · about 2h 10m left",
               "got \(PowerState.battery(percent: 54, minutesRemaining: 130).shortLine)")
        expect(PowerState.battery(percent: 54, minutesRemaining: 45).shortLine
                   == "on battery · 54% · about 45m left",
               "under an hour is not written as 0h")
        expect(PowerState.battery(percent: 54, minutesRemaining: nil).shortLine
                   == "on battery · 54%",
               "no estimate leaves the line at the charge")
        expect(PowerState.wired.shortLine.isEmpty, "a wired Mac says nothing")

        // And the real reader, against this machine, whatever it is: the one assertion
        // here that would catch the dictionary keys changing under us.
        let live = currentPowerState()
        if case let .battery(percent, _) = live {
            expect(percent > 0, "a live battery reading is a real percentage, got \(percent)")
        } else {
            expect(live == .wired, "a live reading is one of the two states")
        }
    }

    // MARK: - Pausing through a sleep

    /// Collects the gate's pause callbacks, which arrive from whichever transfer
    /// tripped it rather than from this thread.
    private final class Pauses: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Bool] = []
        func append(_ value: Bool) { lock.lock(); values.append(value); lock.unlock() }
        var all: [Bool] { lock.lock(); defer { lock.unlock() }; return values }
    }

    /// The gate is what stands between one closed lid and a run full of failures, so its
    /// state machine is asserted rather than trusted.
    ///
    /// Bridged with a semaphore because the rest of this file is synchronous and runs
    /// before the app exists. Blocking this thread is safe precisely because nothing in
    /// here touches the main actor -- and with it blocked, `expect`'s counter still has
    /// only one thread reaching it.
    private static func checkDownloadGate() {
        let finished = DispatchSemaphore(value: 0)
        let pauses = Pauses()

        Task {
            let gate = DownloadGate { pauses.append($0) }

            // Two failures are two bad assets, not an outage: nothing is held back.
            await gate.failed()
            await gate.failed()
            var paused = await gate.isPaused
            expect(!paused, "two failures in a row do not pause the run")
            await gate.waitUntilOpen()   // returns at once, or this check hangs

            await gate.failed()
            paused = await gate.isPaused
            expect(paused, "\(DownloadGate.strikesBeforePause) failures in a row pause the run")

            // The other three transfers in flight are failing from the same cause.
            // One outage, not four: they must not each stretch the wait or report a
            // pause of their own.
            await gate.failed()
            await gate.failed()

            // Park a waiter on the shut gate, then wake it the way coming back from
            // sleep does. The elapsed time has to show both halves: that it really
            // blocked, and that it did not sit out the remaining five seconds.
            let waiter = Task {
                let clock = ContinuousClock()
                return await clock.measure { await gate.waitUntilOpen() }
            }
            try? await Task.sleep(for: .milliseconds(400))
            await gate.wake()
            let held = await waiter.value
            expect(held > .milliseconds(300), "a shut gate holds transfers back, waited \(held)")
            expect(held < .seconds(4), "waking opens the gate early, waited \(held)")
            paused = await gate.isPaused
            expect(!paused, "waking resumes the run")

            // Strikes survive the reopening, so the first failure after it shuts the
            // gate again -- for longer. This is the escalation that stops a dead
            // connection being retried every five seconds for an hour.
            await gate.failed()
            paused = await gate.isPaused
            expect(paused, "a failure straight after resuming shuts the gate again")

            // One success says the connection is back: the tally starts over.
            await gate.succeeded()
            paused = await gate.isPaused
            expect(!paused, "a success opens the gate")
            await gate.failed()
            await gate.failed()
            paused = await gate.isPaused
            expect(!paused, "a success forgets the earlier strikes")

            expect(pauses.all == [true, false, true, false],
                   "each pause and resume is reported exactly once, got \(pauses.all)")
            finished.signal()
        }

        finished.wait()
    }

    // nonisolated(unsafe) because this whole enum runs on one thread before the app
    // exists: run() is called from App.init, walks the assertions in order and calls
    // exit() on the first failure or at the end. Nothing else can reach it.
    nonisolated(unsafe) private static var passed = 0

    private static func expect(_ condition: Bool, _ label: String) {
        if condition {
            passed += 1
        } else {
            print("FAIL: \(label)")
            exit(1)
        }
    }

    private static func check(_ got: [PlannedResource], _ want: [PlannedResource], _ label: String) {
        expect(got == want, "\(label)\n  want: \(want)\n  got:  \(got)")
    }
}
