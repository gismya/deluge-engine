# The card, the image and storage

Part of the [implementation notes](../implementation-notes.md): the card image builder
(`engine/platform/card_image.cpp`), the sector device and its write overlay (`host_diskio.cpp`), FatFS, and the
Engine's child processes.

## Content and licences

- **`pack/` isn't all CC0.** `pack/LICENSES.md` has a "Derived from the factory presets" section with no CC0 claim.
  Tests use only the files listed under "Generated files" (`tools/cc0_card.py` copies exactly those). (E1, G5, G15)

## The card image

- **`newfs_msdos` can't format a plain file on macOS 26** ("Cannot get partition offset"), though macOS 27 can with an
  explicit geometry. `card_image.cpp` attaches it with `hdiutil attach -nomount` and formats `/dev/rdiskN`. FAT32
  with 32 KiB clusters needs ~2.1 GB, so the image is sparse. (E1, E3)
- **Never change `card.img` in place.** A refresh clones it (`clonefile()`), updates and `fsync`s the clone and renames
  it over, under `build.lock`, so readers keep their old inode. A live firmware doesn't see presets added since it
  opened the image until a restart, except the late files serve copies into its overlay. (E3, E12, E45)
- **`._engine-save-*` stays out of images only because `scanFolder` skips every name that starts with a dot.** Keep
  that skip if the scan changes, or a crash's half-written save reaches the card image and the Catalog. (E45)
- **A late file is found by size and mtime against the booted image's manifest, nothing more:** a file put back with
  the same size and an old mtime it kept (`cp -p`, a restore) isn't seen as changed. (E45)
- **`card_folder::foldCase` folds ASCII letters only, while FAT folds Unicode too:** `exists` also asks the folder's
  own `lstat`, which on APFS and FAT volumes folds the rest; a case-sensitive folder holding `é.XML` and `É.XML` would
  pass as two names. (E45)
- **`RENAME_EXCL` fails with ENOTSUP on an MS-DOS or exFAT volume** (a card mounted as the card folder), which has no
  hard links either: `renameExclusive` claims the name with an O_EXCL placeholder there. (E45)
- **A process with the firmware booted can't refresh its own card image:** `buildOrRefreshCardImage` uses the same
  linked FatFS the firmware has mounted, so a CLI verb that writes to the card folder leaves the refresh to the next
  Engine's boot (or a child process, as serve's list helper). (E59)

## FatFS and the sector device

- **The Deluge's `ff.c` doesn't unmount with `f_mount(nullptr, "", 0)`:** it returns early and `FatFs[0]` keeps the old
  pointer, a use-after-free on the next mount. Pass `opt = 1`, and keep a `FATFS` at file scope (`gBuilderFatFs`). (E3)
- **`disk_initialize` must not return `STA_PROTECT` while the write overlay is on,** or FatFS refuses writes with
  `FR_WRITE_PROTECTED` before `disk_write`. The firmware's own boot writes (`SETTINGS/`) land in the overlay, never
  the card folder. (E3, G12)
- **Hold `currentlyAccessingCard` across a modelled read.** Without it, tasks the scheduler runs during the read wait
  re-entered `disk_read` for a 64-sector cluster, overwrote the static `cardDoneAt` and spun ~2.9 ms without the audio
  routine: a DMA overrun. `host_diskio.cpp` freezes `E259`/`E258` on nested access, as `RZA1/diskio.c` does. (E3)
- **Rewriting one overlay file reuses its clusters:** `FA_CREATE_ALWAYS` frees the chain and sets FatFS's allocation
  hint just before it (`ff.c`, "Reuse the cluster hole"), so repeated recovery copies don't grow the overlay. A write to
  another file in between would move the hint. (E44)

## Child processes

- **Spawns pass `POSIX_SPAWN_CLOEXEC_DEFAULT`.** `pipe()` then `fcntl(FD_CLOEXEC)` leaves a moment in which another
  thread's spawn inherits the pipe and holds its read end open. `addinherit_np` of a closed fd fails the spawn with
  EBADF; fd 2 is safe only because `spawnChild`'s `pipe()` would have taken it. (E15, E33)
