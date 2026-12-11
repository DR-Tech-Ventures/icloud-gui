# Changelog

## 1.7.2

**Album names fit in the sidebar.**

- **The sidebar opens wide enough to read album names**, including smart albums, on
  smaller screens. It used to start at its narrowest, which cut names off beside their
  counts. The window's minimum width grows by the same amount so the toolbar keeps
  every button.

## 1.7.1

**Find out about new versions without remembering to look.**

- **Check for Updates Automatically**, a new item in the iCloud GUI menu, checks GitHub
  when the app opens, at most once a week, and says nothing unless a newer release is
  out. It is off by default: the app still makes no network request you have not asked
  for. A launch while offline is simply tried again next launch.
- **The update alert says what is new.** It lists the headlines from the release notes
  above the install instructions, so you can decide whether to update without opening
  the release page.

**A missing destination folder is called that.**

- **Download says when the saved folder is missing.** If the saved folder is
  missing -- the drive is unplugged, mounted under another name, or the app is used on a
  different Mac -- Download now says the folder isn't there and to reconnect the drive or
  choose it again, instead of *the file ".icloudgui-write-test-…" doesn't exist*.

## 1.7

**Year / month folders.**

- **A new layout, Year / month folders**, files photos as `2026/12/IMG_1234.HEIC`: a
  folder per year with a folder per month inside it, and no day level. Months are
  zero-padded (`09`, not `9`) so they sort in order in NAS file browsers and the
  Terminal, not only in Finder. Pick it from **File Options → Organise into**. As with the
  other layouts, switching affects new downloads only; files already saved stay where
  they are and are not fetched again.

**A drive the Mac cannot write to is caught before the run, not hours into it.**

- **Download checks the destination first.** A drive bought for Windows is usually
  NTFS, which macOS reads but cannot write. Before, every file failed to save, the run
  read three failures in a row as a lost connection, and the status bar sat on *Paused —
  waiting for the connection* with nothing ever reaching the drive. Now the run does not
  start: it says the drive is NTFS and that erasing it as APFS in Disk Utility fixes it.
  The same check catches a folder the app has no permission to write to.
- **The bar warns as soon as the destination is picked.** A read-only destination shows
  *can't save here* in red beside the free-space figure.
- **Save errors are no longer mistaken for a dropped connection.** A disk that fills up or
  is unplugged mid-run stops the run with the real error, instead of pausing and
  retrying for as long as the run lasts.

## 1.6

**A run survives the laptop going to sleep.**

- **Sleep no longer takes the rest of the run with it.** Idle sleep was already held off
  for the duration of a download, but closing the lid sleeps the machine regardless and
  no app can prevent that. What followed was the real damage: the four transfers in
  flight failed when the connection went, and the queue then served every remaining
  asset to a network that was not back yet, at the speed of failure. One closed lid could
  turn an overnight 35,000-item run into thousands of "failed" rows, nearly all of them
  items that would have succeeded a minute later.
- **Each file gets up to five attempts**, retried in place rather than requeued — the
  index of what is already on disk is a snapshot taken before the run, so an asset put
  back on the queue half-written would not recognise its own output and would write a
  second copy of it.
- **Three failures in a row pause the whole run**, including the assets not yet started,
  and the wait before the next attempt grows 5s → 15s → 30s → 60s until something
  succeeds. Concurrent failures count as one outage, not four. Waking the Mac cuts the
  current wait short instead of sitting out the remainder of a wait that was entered
  before the machine slept.
- **The pause is visible and recorded.** The status bar says *Paused — waiting for the
  connection*, and the pause, the resume and the sleep itself are written to
  `.icloudgui-log.txt` beside the photos, so a gap in an overnight run is explained
  afterwards rather than only while it is happening.
- Nothing about this is specific to sleep: a dropped Wi-Fi link and iCloud throttling look
  identical from inside a transfer, and are now handled the same way.

**And it says so before the run, while there is still something you can do about it.**

- **The bar under the grid shows the power situation** — *on battery · 54% · about 2h 10m
  left* — beside the free-space figure, turning orange under an hour of charge or below a
  fifth of the battery. Read from IOKit and updated the moment the adapter comes or goes,
  so unplugging mid-run shows up straight away. **Low Power Mode** is called out as well,
  because it throttles exactly the kind of background work a long download is.
- **A Mac with no battery is never warned about running on one.** A desktop reports no
  battery source at all, and the reading is written so that this is the case it gets
  right, not the one it guesses at.
- **The run log records which power the run started on**, and the power state at the
  moment the Mac went to sleep.
- Preventing idle sleep works on battery as well as on the adapter, and always did.
  Closing the lid and a flat battery are not preventable by any app — the stronger system
  assertion is documented as AC-only — so the app now says this plainly in the guide
  rather than leaving it to be discovered overnight.
- `--power` joins the diagnostic flags: battery or adapter, charge, time left, and the
  line the status bar would show.

## 1.5

**Albums can be folders now, not just Finder tags.**

- **New "Album folders" layout**, beside date folders and one folder in File Options.
  Your albums become directories: `Albums/Summer Trip/IMG_1234.HEIC`. Until now album
  membership survived a download only as a Finder tag, which works but is invisible to
  anything that is not Finder — a NAS, another machine, a photo indexer walking the tree.
- **Shared albums are kept in their own tree**, `Shared Albums/Family/…`, rather than
  mixed in with your own. They are not equivalent: Apple stores downscaled copies in a
  shared album, about 2048px and 720p for video, so filing them next to full-resolution
  originals would produce a folder that looks like a backup of those photos and is not
  one.
- **Photos in no album are date-foldered, and you choose where.** On a real library
  these are most of the photos, so where they go decides what the destination looks
  like — which is not a call to make on someone's behalf. **File Options → Photos in
  no album** offers date folders at the top level, so the backup reads as the dated
  tree it mostly is with album folders beside it (the default, and what a NAS photo
  indexer pointed at the root expects), or a single `No Album` folder that keeps
  everything uncurated behind one door. The example line under the picker shows the
  path you will actually get. Either way it is foldered by date: 30,000 files in one
  directory is not something you can open. The choice only moves photos in *no* album,
  so changing it never re-files the album folders, and the index means it never
  re-downloads anything.
- **A photo in five albums appears in five folders and takes the space of one.** The
  first copy is downloaded, the rest are hardlinks to it; deleting one leaves the others
  intact. Shares that refuse hardlinks get real copies, which costs space but is never
  wrong. The pre-download size estimate assumes copies, so on a local disk the actual
  figure comes in under what it said.
- **Album names are sanitised like filenames.** An album called `Trip 9/12` writes to
  `Trip 9_12` instead of making a `Trip 9` subdirectory, and two albums with the same
  title share one folder rather than producing `Trip` and `Trip (2)`.
- **The first scan of a big library no longer blocks the Download button for a
  minute.** `PHAssetResource.assetResources(for:)` costs 1.75ms per asset — measured,
  and 99.8% of the comparison — which on a 37,000-item library is over a minute before
  anything could be clicked. When the destination is empty and the index has no rows,
  every photo is new whatever it is called, so that answer is published immediately and
  the sizes are filled in afterwards: the button is live in about two seconds, and the
  status line reads "37,782 new · measuring 23,500 of 37,782…" while the figures
  arrive. Downloading during that is fine — the list is already exact.
- **Every rescan after the first is instant.** The same 1.75ms-per-asset call was being
  paid again on every rescan, and a session rescans whenever you pick an album, change a
  file option or finish a download — the same question, the same answer, a minute at a
  time. Each photo's resource facts are now kept for the session, keyed on the photo and
  its modification date, so an edited photo is re-read and nothing else is. Measured on a
  37,782-item library: first comparison 60.9 seconds, the next 0.28. About 10 MB held at
  that size, released when the app quits.
- **The scan reports progress instead of looking hung.** Both long phases had progress
  callbacks that were being discarded, so the line sat on one unchanging "Comparing
  37,782 items…" for the whole minute. It now counts up, and the Download button says
  "Checking folder…" with a spinner rather than being grey for no stated reason.
- **Fixed: with a destination remembered from last launch, nothing was ever compared.**
  The analysis was triggered by the album changing, but the assets it needs arrive
  about a second later, so it gave up on an empty list and was never asked again. The
  status line stayed blank and the figures never appeared. It now runs when the assets
  arrive.
- **Fixed: a syncing library restarted the scan over and over.** iCloud sync fires
  library changes, which re-select the current album and re-fetch an identical list of
  assets; each one started the comparison again from zero, so on a big library it never
  reached the end and the size figures never appeared. The list is now compared before
  anything is restarted.
- **Fixed: selecting photos did not change the size or the space warning.** Both read
  the whole album's total, so selecting a single photo still reported "37,781 new
  (311.49 GB) · not enough". They now follow the selection, from per-asset figures the
  scan already had — no rescan, a dictionary lookup per selected photo.
- **The space line says which volume, and how far short.** `102.4 GB free` became
  `102.4 GB free on Photos NAS`, and a run that cannot fit now states the gap —
  `209.1 GB short on Photos NAS — 102.4 GB free` — instead of leaving the subtraction
  to the reader. It still never claims a run *will* fit while any size is unknown.
- **The Download button explains why it is grey** when hovered: no destination chosen,
  still checking, nothing selected, or everything already downloaded.
- **File Options now shows where a photo will land**, under the layout picker:
  `Albums/Summer Trip/IMG_1234.HEIC`. It is generated by the same function that writes
  the files, so it follows the date-prefix toggle as well. The static per-layout
  descriptions it replaces were never displayed by anything and had already drifted —
  they showed `IMG_1234.HEIC` while dated filenames were being written.
- **Photos already at the destination carry a green tick on their tile.** The count in
  the status bar answers "how many", which is not the question you have while scrolling
  a library. The tick only appears once a destination has been scanned; before that the
  app knows nothing either way and shows nothing.
- **Adding a photo to an album after it is downloaded does not re-file it.** The index
  already has that photo, which is the same mechanism that keeps everything else from
  being fetched twice. Deleting `.icloudgui-index.tsv` and rescanning fills in the
  missing album folders from the copies already on disk, without re-downloading them.

## 1.4.1

**"Check for Updates…" no longer tells Homebrew users to do the wrong thing.**

- **The update alert now covers both ways of installing.** It said to open the disk image
  and drag the app into place, which is right if that is how you installed it and wrong
  if you used `brew install --cask`: dragging a disk image over a Homebrew-managed copy
  leaves Homebrew still believing the old version is there, and `brew upgrade` will not
  put that right afterwards. The alert now gives the `brew upgrade` command first and the
  disk image instructions after it.

  It does not try to detect which applies. Homebrew moves the app into `/Applications`
  rather than symlinking it, so a brew-installed copy looks identical from the inside;
  telling them apart would mean hunting for a Caskroom beside a guessed prefix, and
  guessing wrong would land right back on confident advice that breaks someone's install.

## 1.4

**Requires macOS 27. The app now tells you how big a download is before it starts.**

- **macOS 27 is the minimum.** 1.3.x ran on macOS 26. If you are on Tahoe, stay on
  [1.3.1](https://github.com/DR-Tech-Ventures/icloud-gui/releases/tag/v1.3.1) — the last
  release that runs there. It is complete, and the only thing it lacks is the download
  size estimate below, which needs an API that does not exist before macOS 27.
- **The destination line now says how much there is to fetch**, not just how many files:
  "1,240 new (1,312 files, 8.4 GB)". That comes from `PHAssetResource.dataSize`, which is
  new in macOS 27 and is the whole reason for the version bump.
- **It warns when the download will not fit**, instead of guessing from a fixed
  threshold. The free-space figure turns red and says "not enough" when what is still to
  download is larger than the space left. Previously it went orange under 25 GB, which is
  ample for a 3 GB run and hopeless for a 200 GB one.
- **Unknown sizes are reported as unknown.** PhotoKit only knows a resource's size once
  it is local, so for an iCloud-only library many sizes come back nil — which is the
  common case here, not the exception. Those are counted separately and the total reads
  "at least 8.4 GB" rather than pretending to be complete. The app never claims a run
  *will* fit: with sizes missing that is not something it can know, and for a backup tool
  guessing in the reassuring direction is the failure that actually costs you photos.
- **`PHAssetResource.originalFilename` is deprecated in macOS 27**, so filenames now come
  from `filename`. That property is optional where the old one was not, and the fallback
  is deliberately the deprecated property rather than a name of our own: the download
  ledger keys on the path it wrote, so a photo whose name changed between versions would
  read as missing and be downloaded a second time. Every file already on disk stays
  recognisable.
- **CI now builds against the same SDK as releases.** It ran on the `macos-26` image,
  which carries Xcode 26.6 and so compiled against the macOS 26 SDK, while releases were
  built against 27. The step that checks the stamped SDK could never have caught that — it
  compares the binary against whatever SDK the machine running it has, so it passed on
  both while the two disagreed.

## 1.3.2

**Never published as a release.** It was prepared, tagged nothing, and 1.4 arrived first,
so everything below shipped in 1.4 instead. Kept here because the work is real and the
version number appears in the repository's history; there is no 1.3.2 to download.

**Hardening, from an audit that found no vulnerabilities.** Nothing here fixes a bug you
could hit. Three places were doing more than they needed to, and all three are cheaper to
narrow now than to explain later.

- **"Check for Updates…" now refuses a release page that is not on GitHub.** The URL it
  opens came out of the JSON reply and went straight to `NSWorkspace.shared.open`, which
  hands whatever it is given to LaunchServices — a `file:///` path or a registered app
  scheme included. It took breaking TLS to put a hostile value there, so this was never
  a live hole; but the scheme and host are now checked instead of assumed, and a reply
  that names anywhere else is reported as not having come from GitHub. The self-check
  covers the lookalike cases (`github.com.evil.example`, `github.com` in the path).
- **CI states its own token permissions.** The repository default is already read-only,
  but that is a setting in the web UI rather than a line in the workflow, so flipping it
  would quietly widen every job at once. `permissions: contents: read` now lives in
  `ci.yml`, where a change to it appears in a diff. The checkout also runs with
  `persist-credentials: false`: nothing after it uses git, and the default left the token
  sitting in `.git/config` for the rest of the job.
- **`setup-signing.sh` no longer imports the local signing key with `-A`.** That flag lets
  any application use the key without prompting, which made the `-T /usr/bin/codesign`
  next to it meaningless. codesign is the only thing that ever needs it. The certificate
  is self-signed and local, so nothing signed with it was ever distributable — the key
  simply had wider reach than the one tool that uses it. Builds are unaffected.

## 1.3.1

**The toolbar stops shifting when you change album.**

- **The toolbar no longer slides sideways with the album name.** A unified toolbar lays
  its items out after the window title, so the grouping picker and the sort button sat a
  different distance from the left edge for every album — "Recents" and "Recently Added"
  moved the whole row by the width of eight characters. The controls are now anchored to
  the trailing edge by a single flexible `ToolbarSpacer`, and the title grows into the
  empty space beside them instead of pushing them.
- **The download button keeps one width.** Its label carries a count, and the count
  arrives a moment after the album does because the fetch runs off the main actor — so
  the button resized itself just after every album change, dragging the three controls
  to its left along with it. It is now fixed at the width of a six-figure count.
- **The subtitle is never blank.** An empty subtitle makes macOS draw the title as a
  single centred line rather than a stacked title and subtitle, so selecting Hidden or
  Recently Deleted changed the size and baseline of the album name. Those albums now say
  "Unavailable to other apps" and the title stays put.

## 1.3

**Requires macOS 26. The app icon is now layered and drawn by the system.**

- **macOS 26 is the minimum.** 1.2 ran on macOS 14 and later. If you are on Sonoma or
  Sequoia, stay on 1.2 — it is complete and still works. Everything the app does that
  people care about, it already did there.
- **Swift 6 language mode**, with compile-time data-race checking on. Three pieces of
  shared mutable state that the compiler could not prove safe are gone rather than
  annotated away: the demo flag is read from the arguments instead of assigned at launch,
  the run log builds its date formatter per call instead of sharing one, and the probe's
  log is a locked type instead of a captured local — that last one was a real data race
  that happened not to fire.
- **The toolbar's two halves are now separate Liquid Glass groups**, via `ToolbarSpacer`.
  It needs the macOS 26 SDK, which is why 1.2 left it out.
- **The window appears about three times sooner** — 1.5 seconds to 0.47 on a
  35,000-asset library. Every PhotoKit query now runs off the main actor: enumerating
  the 77 albums, fetching the assets, and rebuilding after a library change. Previously
  all of it ran on the main actor inside the first render, so the window itself could not
  draw until the library had finished loading. Main-actor work at launch went from about
  800ms to about 70ms.
- **The grid no longer stutters while a download runs.** Every library change rebuilt all
  35,000 assets on the main actor, and a download makes the library change constantly.
  That rebuild moved off the main actor too.
- **Finder tags use `URLResourceValues.tagNames`** instead of hand-writing a property
  list into the extended attribute with `setxattr`. The setter needs macOS 26, which is
  now the deployment target. The attribute written is identical, which the self-check
  confirms by reading it back both ways.
- **Timings are in the log.** `loadAlbums.enumerate`, `select.fetch`,
  `select.rebuildSections`, `change.rematerialise` and time-to-window are recorded on
  every launch, so "it feels slow" can be answered from a bug report rather than a
  special build.
- **Layered app icon.** `Icon/AppIcon.icon` carries a gradient fill and a single glyph
  layer -- no container, no shadow, no specular highlight. On macOS 26 the system draws
  all three itself, and differently per appearance (default, dark, clear, tinted), so the
  glyph picks up real edge lighting and depth instead of the flat bitmap 1.2 shipped.
  `build.sh` compiles it with `actool` into `Assets.car`.
  The hand-rendered `AppIcon.icns` still ships beside it as the fallback for a build
  without Xcode -- it is drawn per size from 16 to 1024, where `actool`'s own generated
  fallback stops at 256.
- **Building still does not require Xcode.** `actool` ships inside `Xcode.app` and not in
  the Command Line Tools, so the layered icon is compiled only when it is available.
  Without it the build says so and ships the `.icns` alone. CI has Xcode and now asserts
  the layered icon was produced, because skipping it silently is the failure worth
  catching.
- `Icon/Layers/` is gone, replaced by the real `Icon/AppIcon.icon` document. 1.2 shipped
  those two PNGs as a hand-off to Icon Composer; the format turned out to be plain JSON
  beside a PNG, so the hand-off is not needed and the icon is fully scripted.

**Fixes**

- **`--shot` waited a fixed nine seconds for the window and gave up if it was not there.**
  When launch got slower than that guess it exited with code 3 and no file, which is a
  miserable thing to diagnose from a missing screenshot. It now waits for the window to
  appear, and applies `--album` and `--group` once the window is up rather than on a
  separate timer that could lose the race and capture the wrong grouping.
- **A library change could cancel the album recount it had just scheduled.** The debounce
  and the enumeration shared one task handle, so the reload cancelled the task it was
  running inside.

## 1.2

**The interface has been rebuilt around the window toolbar, and the app now adopts the
Liquid Glass design on macOS 26 and later.**

- **Liquid Glass.** The app was compiling against the current SDK but telling macOS it
  was not: SwiftPM stamps the binary's recorded SDK version from the deployment target,
  so the linked-on-or-after check that gates the new design saw 14.0 and served the old
  appearance. The build now stamps the real SDK version while the deployment target
  stays at macOS 14, so nothing is dropped — macOS 14 through 25 look exactly as before.
- **Controls moved into the toolbar.** The title bar was empty while four rows of
  controls were stacked under the grid. Grouping, sort order, thumbnail size, the
  destination, File Options and Download are now in the window toolbar, and what is left
  below the grid is a single status line.
- **The window has a title again** — the selected album and its item count, so the app
  names itself properly in Mission Control and the Window menu.
- **Filter the sidebar.** A search field above the album list, which matters once a
  library has more albums than fit on screen.
- **One destination menu** replaces the separate Destination button, path button and
  rescan button: choose the folder, reveal it in Finder, or reload and rescan.
- **Only new** is now **Only download what is missing**, in File Options. The Download
  button already said `Download 1,247 New` when it was on, so the separate checkbox was
  repeating it.
- **Check for Updates…**, in the iCloud GUI menu. It asks GitHub for the latest release
  tag and offers to open the release page. Deliberately manual: a background updater
  would tell a server this Mac is running the app every few hours, which would make the
  app's own privacy claim untrue. It does not install anything either — replacing a
  running bundle changes the code signature macOS ties the Photos grant to.
- **Releases ship as a disk image** instead of a zip, with an `/Applications` shortcut
  to drag onto. Running the app out of `~/Downloads` is how people end up re-granting
  Photos access every time it moves.
- **The window opens wide enough to use.** It now opens at 1280×840 and will not go
  below 1180 wide — narrower than that and macOS folded the toolbar's trailing items,
  Download included, into a "»" overflow menu.
- Thumbnail size is remembered between launches, and its slider moved to the bar under
  the grid where there is room for it.
- Item counts in the status line are written with thousands separators, matching the
  sidebar and the counts the guide quotes.

**Fixes**

- **`./run.sh` could silently run the previous build.** `build.sh` deletes the app bundle
  before reassembling it, but a running instance survives that — macOS keeps the inode
  alive while the process holds it — and `open` then *activates that stale process*
  rather than launching what was just built. Same pid, old binary, old arguments, running
  against a bundle whose resources no longer exist, which is why it would later vanish
  with no crash report. `build.sh` now quits an instance running from its own bundle
  first, targeted by path so a copy in `/Applications` is left alone.
- **Lifecycle breadcrumbs in the macOS unified log** (`log show --predicate 'subsystem ==
  "com.drtechventures.icloudgui"'`). Launch, Photos authorisation, album loads, and
  orderly termination. A `launched` line with no `terminating normally` after it is how
  you tell "killed" from "quit" — a distinction no crash report can make, because being
  killed is not a crash.

## 1.1

**A record of every run is now kept at the destination.**

- **Run log** (`.icloudgui-log.txt`) — one line per run start, per failure and per run
  end, written unbuffered so a crash cannot take it with it. Failures record the
  filename, the asset identifier and the reason, so a photo that did not make it can be
  traced back. Previously failures lived only in memory and vanished when the app quit,
  which for a backup tool loses the half that matters.
- Finder tag writes are now reported rather than swallowed, so a share that rejects
  extended attributes shows up in the log instead of quietly producing untagged files.

**Fixes**

- **Automatic downloads are capped at 200 items.** Enabling auto-download before a first
  full backup would previously begin transferring an entire library unattended —
  hundreds of gigabytes, with nothing watching free space. Larger batches now wait for a
  click.
- Hidden and Recently Deleted moved from Library to a new **Utilities** section at the
  bottom of the sidebar. Both usually read "—" because macOS withholds them, and sitting
  directly under All Photos made the first three rows look broken.
- `--album` and `--group` now work without `--shot`; they were parsed inside the
  screenshot path and silently did nothing on their own.

## 1.0

First release. Browse an iCloud Photos library and download full-resolution originals to
a Mac or a NAS, using Apple's PhotoKit — no Apple ID password, and Advanced Data
Protection can stay enabled.
