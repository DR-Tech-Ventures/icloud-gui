import Photos
import SwiftUI

struct ContentView: View {
    @StateObject private var store = PhotoStore()
    @StateObject private var downloader = Downloader()
    @StateObject private var dest = DestinationModel()
    /// Shared rather than owned: one subscription to IOKit for the app.
    @ObservedObject private var power = PowerMonitor.shared

    @AppStorage("destinationPath") private var destinationPath = ""
    @AppStorage("includeOriginals") private var includeOriginals = false
    @AppStorage("onlyNew") private var onlyNew = true
    @AppStorage("folderLayout") private var layoutRaw = FolderLayout.dateFolders.rawValue
    @AppStorage("datePrefix") private var datePrefix = false
    @AppStorage("unfiledPlacement") private var unfiledRaw = UnfiledPlacement.dateFolders.rawValue
    @AppStorage("finderTags") private var writeFinderTags = true
    @AppStorage("autoDownload") private var autoDownload = false
    @AppStorage("thumbSize") private var thumbSize = 132.0
    /// The set we last auto-started on, so a persistently failing item cannot put the
    /// app in a download loop.
    @State private var lastAutoAttempt: Set<String> = []
    @State private var showFailures = false
    @AppStorage("hasSeenGuide") private var hasSeenGuide = false
    @State private var showGuide = false

    var body: some View {
        Group {
            if store.isAuthorized {
                library
            } else {
                PermissionView(status: store.status) { await store.requestAccess() }
            }
        }
        .frame(minWidth: 1240, minHeight: 700)
        .task {
            // Let the window get on screen before the library work starts. Loading a
            // 35,000-asset library is most of a second of PhotoKit queries on the main
            // actor, and doing it inside the first render meant the window itself did
            // not appear until it finished. The content arrives at the same moment
            // either way; the difference is whether anything is on screen while it does.
            try? await Task.sleep(for: .milliseconds(1))
            if store.isAuthorized { store.loadAlbums() }
            if !destinationPath.isEmpty { dest.url = URL(fileURLWithPath: destinationPath) }
            refresh()
            if !hasSeenGuide { showGuide = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showGuide)) { _ in
            showGuide = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .selectAlbumForShot)) { note in
            guard let name = note.object as? String else { return }
            // Exact match first, so "Panoramas" cannot land on some other album that
            // merely contains the text; fall back to a substring match.
            let album = store.albums.first { $0.title.compare(name, options: .caseInsensitive) == .orderedSame }
                ?? store.albums.first { $0.title.localizedCaseInsensitiveContains(name) }
            let report = album.map { "matched: \($0.title) (\($0.count))" }
                ?? "NO MATCH for \(name); available: \(store.albums.map(\.title).joined(separator: ", "))"
            try? report.write(to: URL(fileURLWithPath: "/tmp/icg-album-match.txt"),
                              atomically: true, encoding: .utf8)
            if let album { store.select(album) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .setGroupingForShot)) { note in
            guard let raw = note.object as? String,
                  let g = DateGrouping(rawValue: raw) else { return }
            store.grouping = g
        }
        .sheet(isPresented: $showGuide) {
            GuideSheet(isFirstRun: !hasSeenGuide) {
                hasSeenGuide = true
                showGuide = false
            }
        }
        // The assets, not the album: they arrive later, and the analysis needs them.
        .onChange(of: store.assetsVersion) { _, _ in refresh() }
        .onChange(of: includeOriginals) { _, _ in refresh() }
        .onChange(of: layoutRaw) { _, _ in refresh() }
        .onChange(of: dest.newAssetIDs) { _, ids in maybeAutoDownload(ids) }
        .onChange(of: datePrefix) { _, _ in refresh() }
        .onChange(of: unfiledRaw) { _, _ in refresh() }
    }

    private var layout: FolderLayout { FolderLayout(rawValue: layoutRaw) ?? .dateFolders }
    private var unfiled: UnfiledPlacement { UnfiledPlacement(rawValue: unfiledRaw) ?? .dateFolders }

    private func startDownload() {
        guard let root = dest.url else { return }
        downloader.start(assets: downloadTargets,
                         destination: root,
                         existing: dest.existing,
                         includeUnmodifiedOriginals: includeOriginals,
                         layout: layout,
                         datePrefix: datePrefix,
                         unfiled: unfiled,
                         writeFinderTags: writeFinderTags)
    }

    /// Above this, an automatic run is a backup rather than a top-up, and wants a
    /// deliberate click. Without the cap, enabling auto-download before a first full
    /// backup would silently begin transferring an entire library — hundreds of
    /// gigabytes, unattended, with no one watching the free space.
    private static let autoDownloadLimit = 200

    /// Starts a download when new photos land, if the user asked for that.
    private func maybeAutoDownload(_ ids: Set<String>) {
        guard autoDownload, !ids.isEmpty, dest.url != nil,
              !downloader.progress.isRunning, !dest.isWorking,
              ids != lastAutoAttempt else { return }
        lastAutoAttempt = ids
        guard downloadTargets.count <= Self.autoDownloadLimit else { return }
        startDownload()
    }

    /// Shown when auto-download declined to start because the batch was too large.
    private var autoDownloadHeldBack: Bool {
        autoDownload && dest.plan != nil && !downloadTargets.isEmpty
            && downloadTargets.count > Self.autoDownloadLimit
            && !downloader.progress.isRunning
    }

    private func refresh() {
        guard dest.url != nil else { return }
        // An album with nothing in it has nothing to compare, and leaving the previous
        // album's figures up would attribute them to this one.
        guard !store.downloadableAssets.isEmpty else { dest.invalidate(); return }
        // Pointless to rescan a folder we are actively writing into, and a finished
        // run already refreshes. New arrivals mid-download are picked up then.
        guard !downloader.progress.isRunning else { return }
        dest.refresh(assets: store.downloadableAssets,
                     includeUnmodifiedOriginals: includeOriginals,
                     layout: layout,
                     datePrefix: datePrefix,
                     unfiled: unfiled)
    }

    private var library: some View {
        NavigationSplitView {
            List(selection: Binding(
                get: { store.selectedAlbum },
                set: { store.select($0) }
            )) {
                ForEach(store.visibleGroups) { group in
                    Section(group.title) {
                        ForEach(group.albums) { album in
                            Label {
                                HStack {
                                    Text(album.title).lineLimit(1)
                                    Spacer()
                                    // A dash, not "0": these are unreadable, not empty.
                                    Text(album.notice == nil ? "\(album.count)" : "—")
                                        .foregroundStyle(.secondary).monospacedDigit()
                                }
                            } icon: {
                                Image(systemName: album.symbol)
                                    .foregroundStyle(album.notice == nil
                                                     ? AnyShapeStyle(.primary)
                                                     : AnyShapeStyle(.secondary))
                            }
                            .tag(album)
                        }
                    }
                }
            }
            // The minimum is what the sidebar actually gets on a smaller screen: the
            // window's own minimum leaves the toolbar no slack, so SwiftUI holds the
            // sidebar at `min` and ignores `ideal`. 220 truncated smart and user album
            // names next to their counts; 280 fits them.
            .navigationSplitViewColumnWidth(min: 280, ideal: 300)
            .searchable(text: $store.albumFilter, placement: .sidebar, prompt: "Filter albums")
        } detail: {
            VStack(spacing: 0) {
                PhotoGrid(store: store, thumbSize: $thumbSize,
                          newIDs: dest.newAssetIDs, knowsDestination: dest.plan != nil)
                Divider()
                statusBar
            }
            // Fills what was an empty title bar, and makes the window name itself in
            // Mission Control and the window menu.
            .navigationTitle(store.selectedAlbum?.title ?? "iCloud GUI")
            .navigationSubtitle(subtitle)
            .toolbar { toolbarContent }
        }
    }

    /// Always non-empty. An empty subtitle makes macOS draw the title as a single
    /// centred line instead of a stacked title and subtitle, so letting it go blank
    /// resized and re-positioned the album name every time the selection moved to or
    /// from an unreadable album.
    private var subtitle: String {
        guard let album = store.selectedAlbum else { return "No album selected" }
        guard album.notice == nil else { return "Unavailable to other apps" }
        let n = album.count
        return "\(n.formatted()) item\(n == 1 ? "" : "s")"
    }

    /// What Download will actually fetch, after the album/selection and the "new only" filter.
    private var downloadTargets: [PHAsset] {
        let pool = store.effectiveAssets
        guard onlyNew, dest.plan != nil else { return pool }
        return pool.filter { dest.newAssetIDs.contains($0.localIdentifier) }
    }

    // MARK: - Window toolbar

    /// Grouping and sort order first, then the destination and the download action.
    /// Before this they were four stacked rows under the grid while the title bar sat
    /// empty. Kept deliberately short: every item added here is one the toolbar can
    /// decide to hide behind "»" at the minimum window width, and Download must never
    /// be the item it picks.
    ///
    /// The ToolbarSpacers split this into two Liquid Glass groups and pin both of them
    /// to the trailing edge. They need the macOS 26 SDK, which the deployment target now
    /// guarantees; before that they were left out so the project would still build on
    /// older toolchains.
    ///
    /// The leading flexible spacer is what keeps the row still. A unified toolbar lays
    /// its items out after the window title, so with the controls packed against the
    /// title every album change -- "Recents" to "Recently Added" -- slid the whole row
    /// sideways by the difference in the two names. Absorbing that slack in one flexible
    /// spacer leaves the title free to grow leftwards into empty space while the
    /// controls stay where they are. There is exactly one flexible spacer for that
    /// reason: a second one would split the slack between them and put half the movement
    /// back.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarSpacer(.flexible)

        ToolbarItem {
            Picker("", selection: $store.grouping) {
                ForEach(DateGrouping.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 170)
            .help("Group the grid by day, month, or year")
        }
        ToolbarItem {
            Button {
                store.newestFirst.toggle()
            } label: {
                Label(store.newestFirst ? "Newest first" : "Oldest first",
                      systemImage: store.newestFirst ? "arrow.down" : "arrow.up")
            }
            .help("Flip the sort order")
        }
        // Splits the view controls from the destination and download cluster into two
        // Liquid Glass groups. Fixed rather than flexible: the flexible one above
        // already claims the slack, and two of them would share it.
        ToolbarSpacer(.fixed)

        ToolbarItem { destinationMenu }
        ToolbarItem { fileOptionsMenu }
        ToolbarItem {
            Button { showGuide = true } label: {
                Label("Guide", systemImage: "questionmark.circle")
            }
            .help("Open the guide (⌘?)")
        }
        ToolbarItem {
            if downloader.progress.isRunning {
                Button(role: .cancel) { downloader.cancel() } label: {
                    Text("Cancel").frame(width: Self.downloadButtonWidth)
                }
            } else if dest.isWorking {
                // A primary button that is simply grey says nothing about why. While
                // the destination is being read there is a real reason, and the button
                // is the thing being looked at, so it carries it.
                Button {} label: {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Checking folder…").lineLimit(1)
                    }
                    .frame(width: Self.downloadButtonWidth)
                }
                .buttonStyle(.borderedProminent)
                .disabled(true)
                .help(downloadHelp)
            } else {
                Button { startDownload() } label: {
                    Label(downloadLabel, systemImage: "arrow.down.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(width: Self.downloadButtonWidth)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(dest.url == nil || downloadTargets.isEmpty || dest.isWorking)
                .help(downloadHelp)
            }
        }
    }

    /// One control for the destination folder, replacing what were three: a Destination
    /// button, the path as a second button, and a separate rescan button.
    private var destinationMenu: some View {
        Menu {
            Button("Choose Destination…") { chooseDestination() }
            if let root = dest.url {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([root])
                }
                Divider()
                Button("Reload Library and Rescan") {
                    store.loadAlbums()
                    store.select(store.selectedAlbum)
                    refresh()
                }
                .disabled(dest.isWorking)
            }
        } label: {
            Label(dest.url?.lastPathComponent ?? "Destination", systemImage: "folder")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 150, alignment: .leading)
        }
        .help(dest.url.map { "Saving to \(abbreviate($0.path))" } ?? "Choose where to save")
    }

    private var fileOptionsMenu: some View {
        Menu {
            Picker("Organise into", selection: $layoutRaw) {
                ForEach(FolderLayout.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.inline)

            // Three layout names on their own say nothing about what you get. These
            // rows are disabled text, so they read as a caption under the picker.
            Text(layoutExample)

            // Only meaningful under the album layout, and showing it elsewhere would
            // invite someone to set it and wonder why nothing moved.
            if layout == .albumFolders {
                Divider()
                Picker("Photos in no album", selection: $unfiledRaw) {
                    ForEach(UnfiledPlacement.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
                Text(unfiledExample)
                Text("Shared albums always get their own folder")
            }

            Divider()

            Toggle("Date-prefix filenames", isOn: $datePrefix)
            Toggle("Keep pre-edit originals", isOn: $includeOriginals)
            Toggle("Write Finder tags", isOn: $writeFinderTags)

            Divider()

            // Was a checkbox of its own in the old bottom panel. The Download button
            // already says "Download 1,247 New" when it is on, so the visible control
            // was repeating what the button said.
            Toggle("Only download what is missing", isOn: $onlyNew)
                .disabled(dest.plan == nil)
            Toggle("Download new photos automatically", isOn: $autoDownload)
        } label: {
            Label("File Options", systemImage: "slider.horizontal.3")
        }
        .help(optionsSummary)
    }

    // MARK: - Status bar

    private var statusBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button("Select All") { store.selectAll() }.disabled(store.assets.isEmpty)
                Button("Select None") { store.selectNone() }.disabled(store.selection.isEmpty)
                Text(selectionSummary).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)

                Spacer(minLength: 12)

                if dest.url == nil {
                    Text("No destination folder chosen")
                        .font(.callout).foregroundStyle(.secondary).fixedSize()
                } else {
                    destinationStatus
                }

                // Lives here rather than in the toolbar: at the minimum window width
                // the toolbar was overflowing its trailing items -- Download included --
                // into the "»" menu, and this is the one view control that is set once
                // and left alone. The status bar has the room.
                Divider().frame(height: 16)
                Image(systemName: "photo").font(.caption2).foregroundStyle(.secondary)
                Slider(value: $thumbSize, in: 84...220).frame(width: 90)
                Image(systemName: "photo.fill").font(.body).foregroundStyle(.secondary)
            }

            // Shared albums hold Apple's downscaled copies, not the originals. Measured
            // on a real library: shared assets cap around 2048px (video 720p) while the
            // same library's own photos are 4284x5712.
            if store.selectedAlbum?.isShared == true {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text("Shared albums store reduced-size copies (about 2048px, video 720p). These are not full-resolution originals.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
            }

            if downloader.progress.isRunning {
                HStack(spacing: 8) {
                    ProgressView(value: Double(downloader.progress.completed),
                                 total: Double(max(downloader.progress.total, 1)))
                        .frame(width: 160)
                    Text("\(downloader.progress.completed)/\(downloader.progress.total)")
                        .monospacedDigit().font(.callout).foregroundStyle(.secondary)
                    // Shown instead of the filename, not beside it: while the gate is
                    // shut nothing is transferring, so a per-file bar would be a lie.
                    if downloader.progress.isPaused {
                        Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                        Text("Paused — waiting for the connection, retrying shortly")
                            .font(.callout).foregroundStyle(.orange).lineLimit(1)
                    } else if !downloader.progress.currentFile.isEmpty {
                        Text(downloader.progress.currentFile)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        // Large videos otherwise sit at one item with no movement for
                        // minutes; this is the only sign the transfer is alive.
                        if let fraction = downloader.progress.currentFileFraction {
                            ProgressView(value: fraction).frame(width: 90).controlSize(.small)
                            Text("\(Int(fraction * 100))%")
                                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            } else if let message = downloader.progress.finishedMessage {
                HStack {
                    Text(message).font(.callout)
                    if !downloader.failures.isEmpty {
                        Button("Show errors") { showFailures = true }.buttonStyle(.link)
                    }
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .sheet(isPresented: $showFailures) {
            FailureList(failures: downloader.failures, logFolder: dest.url) {
                showFailures = false
            }
        }
        .onChange(of: downloader.progress.isRunning) { wasRunning, isRunning in
            // A finished run changes what the destination holds, so the counts are stale.
            if wasRunning, !isRunning { refresh() }
        }
    }

    /// What is missing at the destination, and whether it will fit.
    @ViewBuilder
    private var destinationStatus: some View {
        if dest.isWorking || dest.isSizing {
            ProgressView().controlSize(.small)
        } else if let pending = scopedPending {
            Image(systemName: pending.isEmpty ? "checkmark.circle.fill" : "arrow.down.circle")
                .foregroundStyle(pending.isEmpty ? .green : .accentColor)
        }
        Text(destinationText).font(.callout)
            .foregroundStyle(dest.isWorking ? .secondary : .primary)
            .lineLimit(1).truncationMode(.tail)
        if autoDownloadHeldBack {
            Text("· too many for an automatic run, click Download")
                .font(.callout).foregroundStyle(.orange).lineLimit(1)
        }
        if store.arrivedSinceOpen > 0 {
            Text("· \(store.arrivedSinceOpen) arrived since opening")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        if let root = dest.url, let readOnly = readOnlyProblem(at: root) {
            // Ahead of the space figure: free space on a disk that takes no writes is
            // beside the point, and Download would only stop to say this anyway.
            Text("· can't save here")
                .font(.callout).foregroundStyle(.red).fixedSize()
                .help(readOnly)
        }
        if let root = dest.url, let volume = volumeSpace(at: root) {
            // A known shortfall beats a fixed threshold: 25 GB free is ample for a 3 GB
            // run and hopeless for a 200 GB one. Measured against the selection, so
            // picking one photo is answered for one photo.
            let needed = scopedPending ?? PendingTotal()
            let space = describeSpace(free: volume.free, volume: volume.name, needed: needed)
            Text("· " + space.text)
                .font(.callout)
                // Under 25 GB will not hold a typical library.
                .foregroundStyle(space.short ? .red
                                 : (volume.free < 25_000_000_000 ? .orange : .secondary))
                .help(spaceHelp(volume: volume, needed: needed, short: space.short))
                .fixedSize()
        }
        // Said here because here is where there is still something to do about it. The
        // app holds off idle sleep on battery as well as on the adapter, but nothing it
        // can assert survives a lid closing or a battery running out.
        if power.state.isBattery {
            Text("· " + power.state.shortLine)
                .font(.callout)
                .foregroundStyle(power.state.isPressing ? .orange : .secondary)
                .help(powerHelp)
                .fixedSize()
        }
        if power.lowPowerMode {
            Text("· Low Power Mode")
                .font(.callout).foregroundStyle(.orange).lineLimit(1)
                .help("Low Power Mode throttles background work, which is what a long download looks like to the system. Turning it off in System Settings → Battery makes a big run faster.")
        }
    }

    /// The long form of the power line, where there is room to spell out what the app
    /// can and cannot do about sleep.
    private var powerHelp: String {
        let canAndCannot = "The app holds off idle sleep while downloading, on battery as well as on the adapter. "
            + "It cannot override closing the lid or the battery running out — both sleep the Mac, and a sleeping Mac transfers nothing. "
            + "A run interrupted that way is not lost: it pauses, retries when the connection returns, and anything still missing is picked up by the next run."
        guard case let .battery(_, minutes) = power.state, let minutes else { return canAndCannot }
        return "About \(minutes) minutes of charge left. " + canAndCannot
    }

    /// The long form of the space line, where there is room to spell it out.
    private func spaceHelp(volume: (free: Int64, name: String),
                           needed: PendingTotal, short: Bool) -> String {
        let free = ByteCountFormatter.string(fromByteCount: volume.free, countStyle: .file)
        guard needed.bytes > 0 else {
            return "\(free) left on \(volume.name), where the files are being saved."
        }
        let want = ByteCountFormatter.string(fromByteCount: needed.bytes, countStyle: .file)
        let scope = store.selection.isEmpty ? "this album" : "the photos you have selected"
        let qualifier = needed.isSizeComplete ? "" : " at least"
        return short
            ? "Downloading \(scope) needs\(qualifier) \(want) and \(volume.name) has \(free) left."
            : "Downloading \(scope) needs\(qualifier) \(want) of the \(free) left on \(volume.name)."
    }

    /// What the Download button would actually fetch: the selection when there is one,
    /// the whole album when there is not.
    ///
    /// Both the status line and the space warning read this. They used to read the
    /// plan's own totals, which are always the whole album -- so selecting a single
    /// photo still reported "37,781 new (311.49 GB) · not enough", which is alarming,
    /// wrong, and says nothing about the one photo that was actually going to be
    /// fetched. Costs a dictionary lookup per selected asset; nothing is rescanned.
    private var scopedPending: PendingTotal? {
        guard let plan = dest.plan else { return nil }
        return pendingTotal(plan, scope: store.selection.isEmpty ? nil : store.selection)
    }

    /// The status line itself, scoped the same way. Falls back to the model's own text
    /// while a scan is running, which is where "Scanning…" and "Comparing…" come from.
    private var destinationText: String {
        guard !dest.isWorking, !dest.isSizing, let plan = dest.plan else { return dest.statusText }
        return describePlan(plan, scope: store.selection.isEmpty ? nil : store.selection)
    }

    /// Why the Download button is off, or what it will do when it is on.
    ///
    /// A greyed-out primary button whose reason lives in the opposite corner of the
    /// window is a dead end -- the first question this app was asked about it was why
    /// it was grey, and the answer ("no destination chosen") was already on screen and
    /// still missed. Each branch names the one condition that is actually blocking.
    private var downloadHelp: String {
        if dest.url == nil {
            return "Choose a destination folder first — the Destination menu in the toolbar"
        }
        if dest.isWorking { return "Working out what the destination already has…" }
        if dest.isSizing {
            return "Still measuring how big this is — downloading now is fine, the list is already exact"
        }
        if downloadTargets.isEmpty {
            return onlyNew && dest.plan?.isEmpty == false
                ? "Everything selected is already at the destination"
                : "Nothing is in scope — select some photos, or pick an album that has some"
        }
        let count = downloadTargets.count
        let where_ = dest.url.map { abbreviate($0.path) } ?? ""
        return "Save \(count.formatted()) item\(count == 1 ? "" : "s") to \(where_)"
    }

    /// Where one photo would actually land under the current settings.
    ///
    /// Built by calling the same function the downloader calls, with a stand-in filename
    /// and album, so the menu cannot describe a layout the app does not implement. The
    /// `detail` strings this replaces had already drifted: they ignored the date-prefix
    /// toggle entirely, so the menu showed `IMG_1234.HEIC` while files were being
    /// written as `2024-03-15 IMG_1234.HEIC`.
    private var layoutExample: String {
        relativePaths(creationDate: Date(),
                      filename: "IMG_1234.HEIC",
                      role: .primary,
                      layout: layout,
                      datePrefix: datePrefix,
                      albums: AlbumPlacement(mine: ["Summer Trip"]),
                      unfiled: unfiled).first ?? ""
    }

    /// Where a photo in no album would land -- the other half of the album layout, and
    /// on a real library much the bigger half.
    private var unfiledExample: String {
        relativePath(creationDate: Date(),
                     filename: "IMG_5678.HEIC",
                     role: .primary,
                     layout: layout,
                     datePrefix: datePrefix,
                     unfiled: unfiled)
    }

    /// Compact readout of what File Options is currently set to.
    private var optionsSummary: String {
        var parts = [layout.title]
        if layout == .albumFolders, unfiled == .ownFolder { parts.append("No Album folder") }
        if datePrefix { parts.append("dated names") }
        if includeOriginals { parts.append("+ originals") }
        if writeFinderTags { parts.append("tags") }
        if autoDownload { parts.append("auto") }
        return parts.joined(separator: " · ")
    }

    /// Reserved width for the download/cancel button. The label carries a count, and
    /// that count arrives a moment after the album does -- the fetch runs off the main
    /// actor -- so a button sized to its text resized itself just after every album
    /// change, dragging the three controls to its left along with it. Fixed at the
    /// width of a six-figure count.
    ///
    /// ponytail: measured once, not laid out. A label wider than this scales down by
    /// up to 15% rather than widening the button; past a seven-figure count it would
    /// start to look shrunken, at which point the count belongs in the status bar.
    private static let downloadButtonWidth: CGFloat = 156

    private var downloadLabel: String {
        let n = downloadTargets.count
        if n == 0 { return onlyNew && dest.plan != nil ? "Nothing New" : "Download" }
        let count = n.formatted()
        return onlyNew && dest.plan != nil ? "Download \(count) New" : "Download \(count)"
    }

    private var selectionSummary: String {
        if store.selection.isEmpty {
            return "Whole album in scope"
        }
        return "\(store.selection.count) selected"
    }

    private func abbreviate(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where to save photos (a local folder or a mounted NAS share)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        destinationPath = url.path
        dest.url = url
        refresh()
    }
}

// MARK: - Permission gate

struct PermissionView: View {
    let status: PHAuthorizationStatus
    let request: () async -> Void
    @State private var requesting = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "icloud.and.arrow.down")
                .font(.system(size: 52)).foregroundStyle(.tint)
            Text("iCloud GUI needs access to your Photos library")
                .font(.title2).bold()
            Text("Your photos are read through macOS. No Apple ID password is ever requested or stored, and Advanced Data Protection can stay on.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 460)

            if status == .denied || status == .restricted {
                Text("Access was denied. Enable it in System Settings › Privacy & Security › Photos.")
                    .font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                Button("Open Privacy Settings") {
                    let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!
                    NSWorkspace.shared.open(url)
                }
            } else {
                Button {
                    requesting = true
                    Task { await request(); requesting = false }
                } label: {
                    Text("Grant Photos Access").frame(width: 180)
                }
                .controlSize(.large).buttonStyle(.borderedProminent).disabled(requesting)
            }
        }
        .padding(40)
    }
}

// MARK: - Errors

struct FailureList: View {
    let failures: [DownloadFailure]
    var logFolder: URL?
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(failures.count) item\(failures.count == 1 ? "" : "s") failed").font(.headline)
            Text("Also written to \(RunLog.filename) in the destination folder, so this list survives quitting.")
                .font(.callout).foregroundStyle(.secondary)
            List(failures) { failure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(failure.filename).font(.callout).bold()
                    Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 460, minHeight: 260)
            HStack {
                if let logFolder {
                    Button("Show Log in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(
                            [logFolder.appendingPathComponent(RunLog.filename)])
                    }
                }
                Spacer()
                Button("Done", action: dismiss).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }
}
