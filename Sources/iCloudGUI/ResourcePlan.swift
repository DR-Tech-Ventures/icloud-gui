import Foundation
import Photos

/// Why we are downloading a given resource. Drives filename suffixing.
enum ResourceRole: String {
    case primary              // what the user sees in Photos (edited if edits exist)
    case livePhotoVideo       // the .mov half of a Live Photo
    case rawAlternate         // RAW half of a RAW+JPEG pair
    case unmodifiedOriginal   // pre-edit original, only when the user asks for it

    /// Suffix inserted before the extension so two resources that share an
    /// `originalFilename` (common for edited photos) cannot collide.
    var filenameSuffix: String {
        switch self {
        case .primary, .rawAlternate, .livePhotoVideo: return ""
        case .unmodifiedOriginal: return "_original"
        }
    }
}

struct PlannedResource: Equatable {
    let index: Int          // index into the asset's resource array
    let role: ResourceRole

    static func == (a: PlannedResource, b: PlannedResource) -> Bool {
        a.index == b.index && a.role == b.role
    }
}

/// Decides which of an asset's resources to write to disk.
///
/// PhotoKit hands back every derivative it has: the original, the rendered
/// post-edit version, adjustment blobs, Live Photo pairs, RAW alternates.
/// Downloading all of them wastes space; downloading only `.photo` silently
/// discards the user's edits. This picks the set a backup should actually keep.
func planResources(
    types: [PHAssetResourceType],
    includeUnmodifiedOriginals: Bool
) -> [PlannedResource] {
    func firstIndex(of type: PHAssetResourceType) -> Int? {
        types.firstIndex(of: type)
    }

    var plan: [PlannedResource] = []

    // Primary: prefer the rendered full-size version, which exists only when edited.
    let editedPhoto = firstIndex(of: .fullSizePhoto)
    let editedVideo = firstIndex(of: .fullSizeVideo)
    let rawPhoto = firstIndex(of: .photo)
    let rawVideo = firstIndex(of: .video)

    if let i = editedPhoto ?? rawPhoto {
        plan.append(PlannedResource(index: i, role: .primary))
    }
    if let i = editedVideo ?? rawVideo {
        plan.append(PlannedResource(index: i, role: .primary))
    }

    // Live Photo motion component, edited version preferred.
    if let i = firstIndex(of: .fullSizePairedVideo) ?? firstIndex(of: .pairedVideo) {
        plan.append(PlannedResource(index: i, role: .livePhotoVideo))
    }

    // RAW half of a RAW+JPEG pair. Always kept -- dropping it loses real data.
    if let i = firstIndex(of: .alternatePhoto) {
        plan.append(PlannedResource(index: i, role: .rawAlternate))
    }

    guard includeUnmodifiedOriginals else { return plan }

    // Only meaningful when an edit exists; otherwise the original *is* the primary.
    if editedPhoto != nil, let i = rawPhoto {
        plan.append(PlannedResource(index: i, role: .unmodifiedOriginal))
    }
    if editedVideo != nil, let i = rawVideo {
        plan.append(PlannedResource(index: i, role: .unmodifiedOriginal))
    }
    return plan
}

// MARK: - Filenames

/// The filename PhotoKit reports for a resource.
///
/// macOS 27 deprecated `originalFilename` in favour of `filename`, which is *optional*
/// where the old one was not. The fallback is the deprecated property rather than a name
/// of our own making, and that is the whole point: this app's ledger keys on the relative
/// path it wrote, so an asset whose name changes between versions reads as missing and is
/// fetched again as a duplicate. Falling back to exactly what 1.3 used keeps every
/// already-downloaded file recognisable. Inventing a name here would be the silent-
/// duplication bug the ledger exists to prevent.
///
/// This is the only place either property is read, so the deprecation is one warning in
/// one spot rather than three scattered through the download path.
///
/// ponytail: the deprecated call stays while `filename` is optional. Ceiling: one
/// build-time deprecation warning, deliberately. Upgrade path: delete the fallback when a
/// macOS 28 target makes `originalFilename` unavailable rather than deprecated -- by then
/// every install has written its ledger through a 27 build.
func resourceFilename(_ resource: PHAssetResource) -> String {
    if let name = resource.filename, !name.isEmpty { return name }
    return resource.originalFilename
}

// Tab and newline are stripped so a filename can never corrupt a ledger row.
private let illegalFilenameChars = CharacterSet(charactersIn: "/:\0\t\n\r")

/// Strips path separators so a hostile or odd `originalFilename` cannot escape
/// the destination directory.
func sanitizeFilename(_ name: String) -> String {
    let cleaned = name.components(separatedBy: illegalFilenameChars).joined(separator: "_")
    let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed == "." || trimmed == ".." { return "unnamed" }
    return trimmed
}

/// Inserts `suffix` before the file extension: ("IMG_1.HEIC", "_original") -> "IMG_1_original.HEIC"
func applySuffix(_ filename: String, _ suffix: String) -> String {
    guard !suffix.isEmpty else { return filename }
    let ext = (filename as NSString).pathExtension
    guard !ext.isEmpty else { return filename + suffix }
    let base = (filename as NSString).deletingPathExtension
    return "\(base)\(suffix).\(ext)"
}

/// How downloaded files are arranged inside the destination.
enum FolderLayout: String, CaseIterable, Identifiable {
    case dateFolders   // 2024/2024-03-15/IMG_1234.HEIC
    case monthFolders  // 2024/03/IMG_1234.HEIC
    case flat          // IMG_1234.HEIC
    case albumFolders  // Albums/Summer Trip/IMG_1234.HEIC

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dateFolders: return "Date folders"
        case .monthFolders: return "Year / month folders"
        case .flat: return "One folder"
        case .albumFolders: return "Album folders"
        }
    }
    /// True when a path depends on which albums an asset belongs to, so the caller
    /// has to build the membership index before it can plan any filenames.
    var needsAlbumIndex: Bool { self == .albumFolders }
}

/// Where photos that are in no album land under the album layout.
///
/// Most of a real library is in no album, so this is the bulk of the tree rather than
/// an edge case, and the two answers suit different destinations. At the top level the
/// backup reads as the date-foldered tree it mostly is, with album folders beside it --
/// which is also what a NAS photo indexer pointed at the root expects to walk. Behind
/// one `No Album` folder, the album folders are the first thing you see and everything
/// uncurated is out of the way.
enum UnfiledPlacement: String, CaseIterable, Identifiable {
    case dateFolders   // 2024/2024-03-15/IMG_1234.HEIC
    case ownFolder     // No Album/2024/2024-03-15/IMG_1234.HEIC

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dateFolders: return "Date folders at the top level"
        case .ownFolder: return "A \"\(AlbumFolder.none)\" folder"
        }
    }
}

/// Which albums one asset belongs to, split by kind because they do not mix on disk:
/// shared albums hold Apple's downscaled copies, so filing them beside full-resolution
/// originals would quietly produce a folder of 2048px photos that looks like a backup.
struct AlbumPlacement: Equatable {
    var mine: [String] = []
    var shared: [String] = []

    var isEmpty: Bool { mine.isEmpty && shared.isEmpty }

    /// Every album name, for Finder tags, where the distinction does not apply.
    var allNames: [String] { mine + shared }
}

/// Top-level folders the album layout writes into.
enum AlbumFolder {
    static let mine = "Albums"
    static let shared = "Shared Albums"
    /// Assets in no album at all, when the user asks for them to be kept apart;
    /// see `UnfiledPlacement`. Date-foldered underneath either way, because on a real
    /// library this is most of them -- a flat folder here would be 30,000 files deep.
    static let none = "No Album"
}

/// Directories one asset's files go in under the album layout, in a stable order.
///
/// Album titles are user text and go on disk, so they are sanitized exactly like
/// filenames: an album called "Trip 9/12" must not write into a "Trip 9" subfolder.
/// Duplicates are dropped because two albums really can share a title, and the same
/// path written twice would collide and come out as "IMG_1234 (2).HEIC".
func albumDirectories(for placement: AlbumPlacement) -> [String] {
    var seen = Set<String>()
    var out: [String] = []
    for (parent, names) in [(AlbumFolder.mine, placement.mine),
                            (AlbumFolder.shared, placement.shared)] {
        for name in names {
            let path = "\(parent)/\(sanitizeFilename(name))"
            if seen.insert(path).inserted { out.append(path) }
        }
    }
    return out
}

/// Prefix for filenames when the user asks for it. Roughly 8% of a real library comes
/// back from PhotoKit named like `488ECD3E-3C17-467B-B85B-FAFE7461DEE8.mp4` -- a date
/// in front is the difference between a browsable folder and a wall of UUIDs.
private let filePrefixFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = .current
    return f
}()

/// Months are zero-padded so "09" sorts before "10" everywhere, not only in Finder,
/// which sorts numbers naturally -- NAS file browsers and `ls` compare text.
private let monthFolderFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy/MM"
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = .current
    return f
}()

private let folderFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy/yyyy-MM-dd"
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = .current
    return f
}()

/// Relative path under the destination root.
///
/// Date folders keep directories small; a flat layout puts everything side by side,
/// which is what some NAS photo indexers expect. Same-name collisions are far more
/// likely when flat, and are resolved by `uniqueURL` plus the ledger, which records
/// the name actually used so repeat runs stay stable.
///
/// For `.albumFolders` this returns the one path that does not depend on album
/// membership: where an asset in no album goes. Anything that knows an asset's albums
/// wants `relativePaths`, which is the only function that can return more than one path.
func relativePath(creationDate: Date?,
                  filename: String,
                  role: ResourceRole,
                  layout: FolderLayout,
                  datePrefix: Bool = false,
                  unfiled: UnfiledPlacement = .dateFolders) -> String {
    var name = applySuffix(sanitizeFilename(filename), role.filenameSuffix)
    if datePrefix, let creationDate {
        let stamp = filePrefixFormatter.string(from: creationDate)
        // Never double-stamp a name that already starts with the same date.
        if !name.hasPrefix(stamp) { name = "\(stamp) \(name)" }
    }
    let dateFoldered = { () -> String in
        let folder = creationDate.map(folderFormatter.string(from:)) ?? "Undated"
        return "\(folder)/\(name)"
    }
    switch layout {
    case .flat:
        return name
    case .dateFolders:
        return dateFoldered()
    case .monthFolders:
        let folder = creationDate.map(monthFolderFormatter.string(from:)) ?? "Undated"
        return "\(folder)/\(name)"
    case .albumFolders:
        switch unfiled {
        case .dateFolders: return dateFoldered()
        case .ownFolder: return "\(AlbumFolder.none)/\(dateFoldered())"
        }
    }
}

/// Every relative path one resource should be written to: one per album under the album
/// layout, exactly one under the others.
///
/// A photo in five albums is five paths. The downloader fetches the first and hardlinks
/// the rest, so the bytes are paid for once; see `Downloader.mirror`.
func relativePaths(creationDate: Date?,
                   filename: String,
                   role: ResourceRole,
                   layout: FolderLayout,
                   datePrefix: Bool = false,
                   albums: AlbumPlacement = AlbumPlacement(),
                   unfiled: UnfiledPlacement = .dateFolders) -> [String] {
    let single = relativePath(creationDate: creationDate, filename: filename,
                              role: role, layout: layout, datePrefix: datePrefix,
                              unfiled: unfiled)
    guard layout == .albumFolders else { return [single] }

    let directories = albumDirectories(for: albums)
    // In no album at all: `single` is already where an unfiled photo goes.
    guard !directories.isEmpty else { return [single] }

    // Flat inside an album -- an album is a curated set, and date folders within one
    // would bury a 40-photo album three directories deep for no gain.
    let name = relativePath(creationDate: creationDate, filename: filename,
                            role: role, layout: .flat, datePrefix: datePrefix)
    return directories.map { "\($0)/\(name)" }
}

/// Stamps the file with the date the photo was taken.
///
/// Without this a downloaded file carries the date it was written, so a 2020 photo
/// looks like it was created today. Finder sorting and NAS photo indexers
/// (Synology Photos, Immich, PhotoPrism) commonly key off file mtime, which makes an
/// otherwise correct backup sort into nonsense.
func applyTimestamps(to url: URL, creationDate: Date?) {
    guard let creationDate else { return }
    try? FileManager.default.setAttributes(
        [.creationDate: creationDate, .modificationDate: creationDate],
        ofItemAtPath: url.path)
}

/// Writes Finder tags onto a downloaded file.
///
/// These live in an extended attribute. Local APFS/HFS+ disks handle them natively;
/// SMB shares usually do too, though some store them in AppleDouble `._` sidecars and
/// others reject them outright. A tag that will not stick must never fail a download
/// that otherwise succeeded, so errors are deliberately swallowed.
/// Returns false if tags were requested but could not be written -- a share that
/// rejects extended attributes, most likely. The caller records that rather than
/// letting it pass silently, which is how a broken tagging feature shipped once.
@discardableResult
func applyFinderTags(to url: URL, tags: [String]) -> Bool {
    guard !tags.isEmpty else { return true }
    let names = Array(Set(tags)).sorted()   // stable, de-duplicated

    // URLResourceValues.tagNames gained a setter in macOS 26, which is the deployment
    // target, so this is the sanctioned API rather than a hand-rolled property list
    // written into com.apple.metadata:_kMDItemUserTags with setxattr. That is what this
    // did while the target was macOS 14: the setter has to exist in the SDK being
    // compiled against, and #available cannot help with that -- it is a runtime check.
    var target = url
    var values = URLResourceValues()
    values.tagNames = names
    do {
        try target.setResourceValues(values)
        return true
    } catch {
        return false
    }
}

/// Appends " (2)", " (3)"... until `isTaken` says the name is free.
/// `isTaken` is injected so the naming rule is testable without touching disk.
func uniqueURL(_ url: URL, isTaken: (URL) -> Bool) -> URL {
    guard isTaken(url) else { return url }
    let dir = url.deletingLastPathComponent()
    let base = url.deletingPathExtension().lastPathComponent
    let ext = url.pathExtension
    for n in 2...9999 {
        let name = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
        let candidate = dir.appendingPathComponent(name)
        if !isTaken(candidate) { return candidate }
    }
    return dir.appendingPathComponent("\(base) (\(UUID().uuidString)).\(ext)")
}
