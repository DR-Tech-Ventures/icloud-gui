<img src="docs/icon.png" width="120" alt="">

# iCloud GUI

A small macOS app to browse your iCloud Photos library and download originals to a
local folder or a mounted NAS share.

**No Apple ID password. Works with Advanced Data Protection enabled.**

![The app showing a photo library grouped by month, with a destination folder chosen](docs/screenshot.png)

<sub>Screenshot taken in the app's `--demo` mode: real interface and real scan output,
with placeholder tiles and generic album names in place of a real library.</sub>

## Why it works this way

There is **no official iCloud Photos API** for third-party apps. There are two ways in:

1. **Reverse-engineered web API** (`pyicloud` / `icloudpd`) — needs your Apple ID
   password, and only works if you turn **Advanced Data Protection off** and enable
   "Access iCloud Data on the Web". Apple also blocks it periodically.
2. **PhotoKit** — Apple's sanctioned framework. This app uses it.

With PhotoKit, macOS itself is already signed into iCloud. The app asks the system
for Photos access, and `PHAssetResourceManager` with `networkAccessAllowed = true`
pulls the **full-resolution originals** down from iCloud on demand.

That means:

- No Apple ID password is ever requested, entered, or stored.
- Two-factor authentication is a non-issue.
- **Advanced Data Protection can stay on.**
- Apple can't break it — it's a public API.

The tradeoff: macOS only, and the Photos app must be signed in with iCloud Photos enabled.

> The permission prompt says *full access* because `PHAccessLevel` has only
> `addOnly` and `readWrite` — there is no read-only level to ask for.
> This app only ever reads; it never modifies your library.

## The built-in guide

On first launch the app opens a guide covering how it works, the four download steps,
every option, and the limits macOS imposes — including **step-by-step instructions for
unlocking Hidden photos and recovering deleted ones**. It is **not** a one-shot splash screen —
reopen it any time from **Help → iCloud GUI Guide** (⌘?) or the **?** button in the
toolbar.

To see the first-run version again:

```bash
defaults delete com.drtechventures.icloudgui hasSeenGuide
```

## Installing

**With Homebrew.** The same signed, notarised release, kept up to date for you:

```bash
brew install --cask dr-tech-ventures/tap/icloud-gui
```

Use the full `dr-tech-ventures/tap/icloud-gui` name rather than the short `icloud-gui`.
Since Homebrew 6.0 a tap outside the official ones has to be trusted before its code is
loaded, and installing by full name is what grants that; short-name commands fail until
you `brew trust dr-tech-ventures/tap`. Upgrades are `brew upgrade --cask
dr-tech-ventures/tap/icloud-gui`.

The cask lives in [DR-Tech-Ventures/homebrew-tap](https://github.com/DR-Tech-Ventures/homebrew-tap).
It is not in Homebrew's own index because [a new cask there](https://docs.brew.sh/Package-Acceptance-Policy)
needs 30 forks, 30 watchers or 75 stars — tripled when the person submitting owns the
repository — and this project has none of those. Nothing is lost by a tap: same install,
same upgrades, same uninstall, only the tap name in front.

If you already have iCloud GUI in `/Applications` from the disk image, Homebrew will not
take over that copy. Move it to the Trash first, then install. Your downloaded photos are
untouched — they live in whichever destination folder you picked, not inside the app —
and because releases are signed with the same certificate, macOS does not re-ask for
Photos access.

**Build it yourself.** There are no dependencies and no Xcode project, so this is three
commands — and a locally built app is never quarantined, so macOS Gatekeeper never gets
in the way:

```bash
git clone https://github.com/DR-Tech-Ventures/icloud-gui
cd icloud-gui
./setup-signing.sh   # once, so the Photos grant survives rebuilds
./run.sh
```

**Check for updates** from the **iCloud GUI ▸ Check for Updates…** menu. It asks GitHub
for the latest release tag, lists what is new, and offers to open the release page. To be
told without asking, turn on **Check for Updates Automatically** in the same menu: the app
then checks at launch, at most once a week, and only speaks up when there is a newer
release. It is off by default, and either way nothing about you or your library is sent.
It is the only network request the app makes on its own behalf; see [SECURITY.md](SECURITY.md).

**Or download a release.** Releases ship as a signed, notarised disk image — open it and
drag **iCloud GUI** onto the **Applications** shortcut inside. Keeping it in
`/Applications` rather than running it out of `~/Downloads` matters here: macOS ties the
Photos permission to where the app lives and how it is signed, so an app that moves
around gets asked for access again.

Released builds are signed and notarised by Apple, and cut by hand rather than by CI so
the signing key never leaves the maintainer's Mac.
Anything else would mean asking you to bypass Gatekeeper on an app that reads your
entire photo library — see [RELEASING.md](RELEASING.md) for why that is not offered.

## Requirements

- macOS 27 or later
- Photos app signed into iCloud with **iCloud Photos** turned on
  (System Settings › [your name] › iCloud › Photos)
- Xcode command line tools (for building)

## Build and run

```bash
./run.sh
```

Builds a release bundle and launches it. To build without launching:

```bash
./build.sh
```

The result is `build/iCloud GUI.app` — move it to `/Applications` if you want to keep it.

## Permissions, and why rebuilding re-prompts

macOS gates Photos access through TCC, which identifies an app by its bundle ID **and
its code signature**. An ad-hoc signature has no stable identity, so TCC pins the grant
to the exact binary hash — and every rebuild changes that hash, meaning macOS re-asks
for Photos access every single time you recompile.

Run this **once** to stop that:

```bash
./setup-signing.sh
```

It creates a local self-signed code-signing certificate in its own keychain. The app's
designated requirement then references the *certificate* rather than the code hash:

```
designated => identifier "com.drtechventures.icloudgui" and certificate leaf = H"650c6db…"
```

That does not change when you recompile, so the Photos grant sticks. You will be asked
to grant access once more after the first signed build, then never again.

Entirely local and reversible — `./setup-signing.sh --remove` deletes the keychain, and
`build.sh` falls back to ad-hoc signing if the identity is absent. No Apple Developer
account is involved.

### If the prompt never appears and access is denied instantly

Almost certainly hardened runtime. **Never add `--options runtime` to the `codesign`
call in `build.sh`** — it makes macOS require a real Team ID to establish provenance
for privacy-sensitive access, and an ad-hoc signature has none, so TCC returns
`denied` without ever showing a dialog.

Diagnose it without guessing:

```bash
open "build/iCloud GUI.app" --args --probe && sleep 5 && cat /tmp/icloudgui-probe.txt
```

That reports the bundle ID, whether the usage description is present, and the Photos
status before and after the request. `--status` reports the status read-only, without
triggering a prompt.

To clear a stuck grant and start fresh:

```bash
tccutil reset Photos com.drtechventures.icloudgui
```

## Contributing

Bug reports and pull requests are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) for
setup, the diagnostic flags, and a list of the Apple restrictions that look like bugs
but are not. Please also read the [Code of Conduct](CODE_OF_CONDUCT.md).

Security issues should go to admin@drtechventures.com rather than a public issue —
see [SECURITY.md](SECURITY.md).

Licensed under the [Apache License 2.0](LICENSE).

## Self-check

The download-planning logic (which resources to keep, filename and collision rules)
is pure and covered by assertions:

```bash
./run.sh --self-check
```

## Using it

1. Click **Grant Photos Access** and approve the system prompt.
2. Pick an album in the sidebar — All Photos, smart albums, and your own albums.
3. Click thumbnails to select. **Selecting nothing downloads the whole album.**
4. Choose a **Destination** — any local folder, or a mounted NAS share.
5. **Download.**

Files land as `Destination/YYYY/YYYY-MM-DD/IMG_1234.HEIC`.

## Folder layout

Four options, all in the **File Options** menu in the toolbar:

| Option | Result |
|---|---|
| **Date folders** (default) | `2024/2024-03-15/IMG_1234.HEIC` |
| **Year / month folders** | `2024/03/IMG_1234.HEIC` — no day level; months zero-padded so they sort in order everywhere |
| **One folder** | `IMG_1234.HEIC` — everything side by side |
| **Album folders** | `Albums/Summer Trip/IMG_1234.HEIC` |

They sit in the **File Options** menu, along with date-prefixed filenames, pre-edit
originals, and Finder tags. The menu shows the **path a photo would actually get** under
whatever is currently selected, built by calling the same function the downloader calls —
so it reflects the date-prefix toggle too, and cannot describe a layout the app does not
implement.

Flat layout makes same-name collisions far more likely (`IMG_0001.HEIC` recurs across
devices and years). Those get a ` (2)` suffix, and because the index records the name
actually used, repeat runs stay stable instead of renumbering.

**Switching layout affects new downloads only.** Files already on disk stay where they
are — the index knows you already have them, so nothing is re-fetched. Reorganising an
existing 200 GB backup is a job for `mv`, not a re-download.

### Album folders

Your albums become real folders:

```
Albums/Summer Trip/IMG_1234.HEIC          your own albums
Shared Albums/Family/IMG_5678.HEIC        iCloud Shared Albums, kept apart
2024/2024-03-15/IMG_9012.HEIC             in no album — foldered by date
```

**Shared albums get their own tree** because they are not the same thing. Apple stores
downscaled copies in a shared album — around 2048px, video 720p — so filing them beside
full-resolution originals would quietly produce a folder that looks like a backup and
is not one. The app says as much in the status bar when a shared album is selected.

**Photos in no album are yours to place.** On a real library they are most of the
photos, so where they go decides what the destination looks like. **File Options →
Photos in no album** offers two answers, and the example line under it shows the path
you will get either way:

| | |
|---|---|
| **Date folders at the top level** (default) | `2024/2024-03-15/IMG_9012.HEIC` — the backup reads as the dated tree it mostly is, with album folders beside it. A NAS photo indexer pointed at the root walks it the same way it walks the date-folders layout. |
| **A "No Album" folder** | `No Album/2024/2024-03-15/IMG_9012.HEIC` — the album folders are the first thing you see and everything uncurated is behind one door. |

Date folders either way: a single flat directory of 30,000 files is not one anyone can
use. The choice only moves photos in *no* album — a photo that is in one is in
`Albums/…` regardless, so changing it never re-files your albums.

Changing it later does not re-download anything: the index already lists those photos
as present. It applies to what you fetch next, like the layout picker above it. If you
have deleted the index, the old tree will not match the new paths, so point the app at
the destination and let it rebuild the index before switching.

**A photo in five albums appears in all five and costs one photo's worth of disk.** The
first copy is downloaded; the rest are hardlinks to it. Delete any one of them and the
others are untouched. A volume that refuses hardlinks — some SMB shares do — gets real
copies instead, which is correct and merely larger. The space estimate shown before a
download assumes copies, so on a local disk the real figure comes in under it.

**Album titles are sanitised on the way to disk.** An album called `Trip 9/12` becomes
`Trip 9_12` rather than a `Trip 9` subdirectory, and two albums sharing a title produce
one folder, not a numbered pair of them.

**One limit.** Adding a photo to a new album *after* it has been downloaded does not
file it into the new folder on the next run: the index already lists that photo as
present, which is the same mechanism that stops everything else being fetched twice.
Delete `.icloudgui-index.tsv` from the destination and rescan — matching on filenames
then finds the album folders that are missing and fills them in, without re-downloading
anything that is already on disk.

## Albums

The sidebar is grouped and sorted:

- **Library** — All Photos
- **Smart Albums** — Favorites, Recently Added, Videos, Live Photos, Selfies,
  Screenshots, Screen Recordings, Panoramas, Bursts, Slo-mo, Time-lapse, RAW,
  Cinematic, Portrait, Long Exposure, Animated (empty ones are omitted)
- **My Albums** — your own albums, alphabetical
- **Shared Albums** — iCloud Shared Albums, alphabetical
- **Utilities** — Hidden and Recently Deleted

Hidden is a real smart album; Recently Deleted is not a collection PhotoKit exposes at
all, and is listed anyway so an Apple restriction does not look like a missing feature.
Both usually read **—**, so they sit at the bottom rather than directly under All Photos.

### Hidden — supported, but macOS may be withholding them

The app sets `includeHiddenAssets` for the Hidden album. Whether you actually get
anything is up to macOS:

**While the Hidden album requires Touch ID or a password, macOS returns nothing to any
third-party app** — even one with full Photos access. This is deliberate and there is
no API around it. Measured on a locked library: the Hidden collection exists, reports
0 under every fetch option, and `isHidden` is `false` on all 35,815 assets. The photos
are simply not handed over.

To download hidden photos:

1. Open **Photos** → **Settings** (⌘,) → **General**
2. Turn off **"Use Touch ID or Password"**
3. Back in iCloud GUI, pick **Reload Library and Rescan** from the destination menu

The Hidden row is always listed, showing **—** rather than a count, and clicking it
explains the setting instead of showing a bare "empty album".

### Recently Deleted — genuinely impossible

**PhotoKit has no Recently Deleted collection.** The subtype enum runs 200–220 with no
trash entry, there is no reference to it anywhere in the framework headers, and
enumerating *every* smart album PhotoKit will return does not produce one. This is not
a gap in this app — no third-party application on macOS can read Recently Deleted.

Having items in Recently Deleted is expected and normal; they are simply invisible to
everything except Apple's own Photos app.

Recently Deleted is still **listed in the sidebar**, showing **—**, because silently
omitting it makes an Apple restriction look like a missing feature — and it is the first
place people go looking. Clicking it explains the situation.

**Workaround:** in Photos, open **Recently Deleted**, select what you want and click
**Recover**. Those photos return to your library and appear here on the next rescan.

### Smart albums beyond the documented list

Albums are collected two ways and merged: each known subtype is requested by name, then
everything else PhotoKit will return is swept up. Both passes are needed — PhotoKit
omits some albums (Recently Added among them) from a bulk `.any` enumeration but returns
them when asked for specifically, while undocumented ones (**Captured by Me**,
**Recently Saved**, **Dual Capture**) only appear in the bulk pass.

### Shared albums are not full resolution

Shared albums can be browsed and downloaded, but **iCloud stores reduced-size copies in
them.** Measured on a real library:

| | Resolution |
|---|---|
| Own library | 4284×5712 |
| Shared album | 1537×2049, 1068×1079 · video 720×1280 |

So shared albums cap around 2048px on the long edge, video at 720p. That is Apple's
storage format, not a limitation of this app — the full-resolution original lives in
the *owner's* library. The app shows this warning when a shared album is selected, so
nobody mistakes it for a full-resolution backup.

## What gets downloaded

For each item, the app keeps what a backup should actually keep:

| Situation | Result |
|---|---|
| Plain photo | the original |
| Edited photo | the **edited** version (toggle **Keep pre-edit originals** to get both, original suffixed `_original`) |
| Live Photo | the still **and** the paired `.mov` |
| RAW + JPEG | **both** — the RAW is never dropped |
| Video | same edited/original rule as photos |

Adjustment blobs and proxies are skipped.

### Burst frames

A burst appears in Photos — and in this app's grid — as a **single representative**.
PhotoKit withholds the remaining frames unless explicitly asked for, so a naive backup
silently drops them. Measured on a real library: 35,815 assets visible, **35,879 with
every burst frame**.

Downloads cover **every frame**. The grid still shows one tile per burst, matching
Photos, so the item count in the status line can exceed the number of tiles — that
difference is the extra frames.

### Finder tags

**On by default.** Every file is tagged with each album it belongs to, and favourites
get a `Favorite` tag. Date foldering means an album's photos end up scattered across
date directories, so the tags are what let you still ask Finder for "everything in
Summer Trip". (If you would rather have the albums as directories, that is the
[album folders](#album-folders) layout — the tags are still written either way.)

Album membership is built by walking each album once — around 60 fetches rather than
tens of thousands of per-asset queries.

Tags are stored in the `com.apple.metadata:_kMDItemUserTags` extended attribute. Local
APFS/HFS+ disks handle them natively and most SMB shares do as well, though some store
them in AppleDouble `._` sidecars and others reject them outright. **A tag that will not
stick never fails a download** — you just get the file without tags.

### Date-prefixed filenames

Optional, off by default. Roughly **8% of a real library** comes back from PhotoKit
named like `488ECD3E-3C17-467B-B85B-FAFE7461DEE8.mp4` — mostly saved videos. Turn this
on and files are written as `2024-03-15 488ECD3E….mp4`, which sorts and reads properly.
A filename that already begins with its own date is not stamped twice.

### File dates match when the photo was taken

Each downloaded file's creation and modification dates are set from the asset's capture
date. Without this a 2020 photo arrives stamped with today's date, which matters because
Finder sorting and NAS photo indexers (Synology Photos, Immich, PhotoPrism) commonly key
off file mtime — an otherwise correct backup would sort into nonsense.

### Why "Keep pre-edit originals" exists

Editing in Photos is **non-destructive**: iCloud keeps the untouched original *and* the
edited render as separate files, plus a recipe of the edits. PhotoKit exposes all three
(`.photo`, `.fullSizePhoto`, `.adjustmentData`). So yes — iCloud really does hold
multiple versions of the same photo.

By default the app saves the **edited** version, because that is the photo you see in
Photos and expect in a backup. Turn the toggle on to also keep the untouched original,
saved alongside as `IMG_1234_original.HEIC`. For an unedited photo there is only one
file and the toggle changes nothing — it never writes a pointless duplicate.

## Only downloading what's new

Pick a destination and the app scans it, then tells you what's actually missing —
*before* you download: **"1,247 new · 34,567 already downloaded"**. **Only download what
is missing** (in File Options) is on by default, so the Download button reads
`Download 1,247 New` and fetches just those.

The figures follow your **selection**. Select one photo and the line answers for that
one photo — `1 new (4.2 MB)` — and the space warning is measured against it too. With
nothing selected it answers for the whole album.

Every photo already at the destination also gets a **green tick in the corner of its
tile**, so which ones you have is visible while scrolling instead of only as a total.
The tick appears once a destination has been scanned — before that the app has no idea
either way, and says nothing rather than guessing.

This works the same whichever layout the files were written in. Album folders are found
by the same destination scan, so pointing the app at a folder it filled earlier reads
`Albums/Summer Trip/IMG_1234.HEIC` back as already downloaded.

### Moving the backup to another disk

**Move the whole folder and nothing is re-downloaded.** USB disk to NAS, NAS to a bigger
NAS, one Mac to another — point the app at the folder in its new home and it reads as
already downloaded.

Two things make that work. The index records **relative** paths, never
`/Volumes/Old USB/...`, so the same tree means the same rows wherever it is mounted. And
the index lives **inside the folder** as `.icloudgui-index.tsv`, so it travels with the
photos — Finder, `cp -a`, `rsync` and `ditto` all copy it, because it is a normal file
that merely starts with a dot.

What to avoid:

- **Copying only the visible subfolders.** Leave `.icloudgui-index.tsv` behind and the
  app falls back to matching filenames. Nothing is lost and no mass re-download happens,
  but two photos from different devices that share a name and a date can no longer be
  told apart. Copy the folder itself, not its contents.
- **Reorganising the tree.** Moving `2024/` out one level, or renaming an album folder by
  hand, makes those paths stop matching and the photos inside them get fetched again.
  The layout is the index's addressing scheme.
- **Keeping two copies in use.** Each destination has its own index. Download to the USB
  disk, copy to the NAS, then keep downloading to both and each one tracks only what it
  was given.

Rows whose file has gone are dropped on the next scan, so deleting photos from the
backup makes them eligible again rather than leaving the index lying about them.

### "102 GB free" — free where?

The space figure is for **the volume the destination is on**, and it says which one:
`102.4 GB free on Photos NAS`. That matters when the destination is a share or a USB
disk, because the Mac's own free space says nothing about whether the backup will fit.

When the download is known to be bigger than the space left, the line turns red and
states the gap rather than leaving you to subtract: `209.1 GB short on Photos NAS —
102.4 GB free`. Hovering spells it out in full, including whether the figure is exact or
a floor.

It will tell you a run **cannot** fit. It never tells you one **will** fit: while any
file's size is still unknown, that is not something it can honestly claim.

### How it decides, and why there's an index file

The **filesystem is the source of truth.** Alongside it, the app keeps an append-only
index at the destination root:

```
.icloudgui-index.tsv     <asset identifier>  <TAB>  <relative path>
```

That file answers exactly one question filenames cannot: **which photo produced which
file.** It matters because two photos from different devices can both be
`IMG_0001.HEIC`, and taken on the same day they land in the same folder. Matching on
filename alone, the second one looks already-downloaded and gets **silently skipped** —
a photo missing from your backup while the app reports success. The index makes each
photo's identity explicit, so the second is stored as `IMG_0001 (2).HEIC` and correctly
recognised on later runs.

**It is a cache, not a database, and you are not locked in:**

- Delete it and the tool still works — it falls back to filename matching (with the
  collision caveat above). It rebuilds as you download.
- It never overrides the filesystem. Delete a photo from the NAS and its row is pruned
  on the next scan, so the photo is fetched again.
- Your photos are plain files in plain date folders. Nothing needs this app to read them.
- It's tab-separated text: `grep` it, diff it, delete it.

Because it lives at the destination, a NAS shared between two Macs stays consistent.

### On a NAS specifically

The app does **one bulk directory scan** rather than checking each expected file. Over
SMB, 40,000 individual existence checks is 40,000 network round trips; one enumeration
is a handful of directory reads. Already-downloaded photos are then settled from the
index without touching PhotoKit at all.

### Rescanning is cheap after the first time

Working out what a photo would be called means asking PhotoKit for its resources, which
costs about 1.75ms — fine once, and the whole of the wait on a big library: 61 seconds
for 37,782 photos. A session then rescans every time you pick an album, change a file
option or finish a download, asking the same question again for the same answer.

Those facts are kept for as long as the app is open, keyed on the photo and the date it
was last modified, so an edited photo is read again and nothing else is. On that same
37,782-item library the first comparison took 60.9 seconds and the next one 0.28. The
cache is around 10 MB at that size and goes away when you quit.

## The library stays live

The app watches your photo library, so photos that arrive while it is open show up on
their own — no reopening, no refresh button needed. Your **selection survives** a
refresh: entries are held by identifier, and only photos that genuinely went away are
dropped. The status line notes how many arrived since you opened the window.

Album counts are recounted too, debounced by two seconds so an import firing a burst of
changes does not recount sixty albums each time.

**Reload Library and Rescan**, in the toolbar's destination menu, forces a full reload
of both the library and the destination scan.

### Downloading new photos automatically

Off by default. In **File Options → Download new photos automatically**: every photo
that arrives is fetched as soon as it appears.

**Turn this on only after a full backup has finished.** Before that, the first change
triggers a download of everything still missing — which can be hundreds of gigabytes.

If an item fails repeatedly it is not retried in a loop: the app remembers the set it
last auto-started on and will not restart on the same one.

**Automatic runs are capped at 200 items.** Above that the app says so and waits for a
click, rather than beginning a several-hundred-gigabyte transfer unattended — which is
what enabling this before a first full backup would otherwise do.

## Browsing by date

The grid is grouped by date with **sticky headers**, switchable between **Day / Month /
Year**, and sortable newest- or oldest-first. Each header has a **Select** button to
take or clear that whole day, month, or year at once.

## Before a full backup: check you have room

A full library is bigger than people expect. Sampling ~900 assets from a real 35,816-item
library gave a mean of **5.8 MB per item** (photos 4.5 MB, videos 26.4 MB) — about
**204 GB** in total.

The bar shows free space on the destination volume next to the path, turning **orange
below 25 GB**. That figure is macOS's "available for important usage", which counts
purgeable caches, so it reads higher than `df`. Treat it as an optimistic ceiling.

If the total does not fit, point the destination at your NAS rather than the home folder.
Running out mid-run is not destructive — completed files stay valid and **Only download
what is missing** picks up exactly where it stopped — but it wastes hours.

### A USB drive bought for Windows will not work as it comes

Many external drives (WD Easystore, Elements, Seagate Expansion) ship formatted
**NTFS**, which macOS reads but cannot write. The app checks before a run starts: a
read-only destination shows **can't save here** in red in the bar, and Download stops
with the reason rather than starting. Erase the drive as **APFS** in Disk Utility to use
it — that deletes everything on it, so copy anything you need off first. APFS is also
what makes the album-folders layout cost one copy of a photo rather than one per album,
because it supports hardlinks and exFAT does not.

If the destination stops taking writes part-way through — the disk fills, or is
unplugged — the run stops and says so, rather than retrying as if the connection had
dropped.

## The Mac stays awake while downloading

A 200 GB run takes hours, and idle sleep would stall every transfer. The app holds an
activity assertion for the duration of a download and releases it when finished.

**Closing the lid still sleeps the machine** — that is not something an app can override.
Leave the lid open, or set Energy Saver to prevent sleep, for an overnight run.

### A run survives a sleep

Sleep used to end a run in everything but name. The transfers in flight failed when the
connection went, and the queue then served the rest of the library to a network that was
not back yet — thousands of "failed" items in seconds, nearly every one of which would
have succeeded a minute later.

Each file now gets up to five attempts, and **three failures in a row pause the whole run**
rather than spending it. The wait before the next attempt grows 5s → 15s → 30s → 60s until
something succeeds; waking the Mac cuts the current wait short rather than sitting it out.
The status bar says **Paused — waiting for the connection**, and both the pause and the
resume are written to `.icloudgui-log.txt`, so a gap in an overnight run is explained the
next morning.

Attempts are not spent while the Mac is asleep — the process is suspended, so nothing runs
— which leaves all five for the gap that is actually visible to the app: the few seconds
Wi-Fi takes to reassociate after waking. The same gate covers a dropped Wi-Fi link or
iCloud throttling, which from inside a transfer look no different from a sleep.
Failures saving to the destination are the exception: a full or read-only disk does not
get better by waiting, so it stops the run with its real error instead of pausing.

### The app tells you when you are on battery

The bar under the grid shows **on battery · 54% · about 2h 10m left** whenever the adapter
is out, beside the free-space figure, and turns orange when there is under an hour of
charge or less than a fifth of the battery. Low Power Mode is called out too: it throttles
background work, which is what a long download is as far as the system is concerned.

The state is read from IOKit and updated the moment the adapter comes or goes, so
unplugging mid-run is visible straight away rather than at the end. Which power the run
started on is written to `.icloudgui-log.txt`, along with the sleep itself — *it stopped
overnight* and *it was on battery* are the same report read a day apart.

A Mac with no battery is never warned about running on one.

### What no setting can fix

Preventing idle sleep works on battery as well as on the adapter, and the app does it for
the length of a run. Nothing an app can assert survives **closing the lid** or the
**battery running out** — both sleep the Mac, and a sleeping Mac transfers nothing. The
stronger of the two system assertions (`caffeinate -s`, "prevent the system from
sleeping") is documented as valid only on AC power, so there is nothing stronger to reach
for on battery.

For a full-library run: plug in, leave the lid open. The app's job is to make the other
outcome survivable rather than to pretend it can be prevented.

## Re-running is safe

Downloads stream to a `.part` file and are renamed only on success, so an interrupted
run never leaves a truncated photo behind. On a repeat run, files already present are
skipped — so you can re-run it as an incremental backup. Same-name items from different
devices or years get a ` (2)` suffix rather than overwriting.

Four downloads run in parallel; iCloud throttles harder than that.

## Layout

| File | Role |
|---|---|
| `ResourcePlan.swift` | Pure logic: resource selection, filenames, collisions |
| `Incremental.swift` | Destination scan, the index/ledger, new-vs-present analysis |
| `DateGrouping.swift` | Pure logic: date bucketing for the grid sections |
| `SelfCheck.swift` | Assertions for the above |
| `PhotoStore.swift` | Authorization, album/asset fetch, thumbnails |
| `Downloader.swift` | Streams originals to disk, bounded concurrency |
| `ContentView.swift` / `PhotoGrid.swift` | UI |
| `Guide.swift` | First-run intro and the reopenable user guide |
| `build.sh` | Assembles + signs the `.app` |
| `setup-signing.sh` | One-time local signing identity so Photos grants survive rebuilds |
