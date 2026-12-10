# The card, the image and storage

Part of the [implementation notes](../implementation-notes.md): the card image builder
(`engine/platform/card_image.cpp`), the sector device and its write overlay (`host_diskio.cpp`), FatFS, and the
Engine's child processes.

## Content and licences

- **`pack/` isn't all CC0.** `pack/LICENSES.md` has a "Derived from the factory presets" section with no CC0 claim.
  Tests use only presets under "Generated files" (the smoke test uses `GEN Sine Sub`). `tools/cc0_card.py` copies
  only the files `pack/LICENSES.md` lists under "Generated files" into a card folder (`build/e2e/card` for the GUI's
  integration test); `make_card(..., extras=[...])` adds fixture folders, each with a `LICENSES.md` that stays off the
  card. On that card AMBIENT's Bass Palette is all pack presets. (E1, G5, G15)

## The card image

- **`newfs_msdos` on a plain file.** It has no `-C` (create an image), so the builder makes a sparse file of the size
  first. macOS 27 formats the plain file given an explicit geometry (`newfs_msdos -F 32 -c 64 -S 512 -s SECTORS -h 255
  -u 63 -o 0 FILE`); macOS 26 refuses even with `-o 0` ("Inappropriate ioctl for device … Cannot get partition
  offset"). There `card_image.cpp` attaches the file as a raw disk with no mount (`hdiutil attach -imagekey
  diskimage-class=CRawDiskImage -nomount FILE` gives `/dev/diskN`), formats `/dev/rdiskN` and detaches it. `hdiutil`
  warns on macOS 27 that it is deprecated in favour of `diskutil image attach --noMount`, which macOS 26 may not have.
  FAT32 with 32 KiB clusters needs at least 65525 clusters, so the image is at least about 2.1 GB, sparse (4 MB on disk
  for one preset). The firmware's `scripts/generative/fat_image.py` writes files onto an image with no mount. (E1, E3)
- **`runProcess` and `parseHdiutilDevice`.** stdout and stderr go to separate pipes, and only a line-leading
  `/dev/diskN` on stdout counts as the device (`/dev/disk0` is refused). (E3)
- **Builders run one at a time and never change `card.img` in place.** A per-entry `flock` on `build.lock` serializes
  builders and guards the folder scan (`scanFolder` runs inside the lock). An incremental refresh clones `card.img` to
  `card.img.tmp` with `clonefile()` (a full rebuild on `ENOTSUP`/`EXDEV`), updates and `fsync`s the clone, renames it
  over `card.img`, and records the new inode through `manifest.tsv.tmp` → `manifest.tsv`. Readers keep their old inode
  intact, and an interrupted refresh leaves both files untouched. A live firmware that opened the old image doesn't see
  presets added since until a restart. (E3, E12)

## FatFS and the sector device

- **The Deluge's `ff.c` doesn't unmount with `f_mount(nullptr, "", 0)`.** `firmware/src/fatfs/ff.c:3663-3666`
  short-circuits with `if (cfs && opt == 0) return FR_OK;` without checking `fs != nullptr`, so `FatFs[0]` keeps
  pointing at the old `FATFS`: a use-after-free on the next `f_mount` if it lived on a stack frame. Pass
  `f_mount(nullptr, "", 1)`, and keep the builder's `FATFS` at file scope (`gBuilderFatFs` in `card_image.cpp`). (E3)
- **`disk_initialize` must not return `STA_PROTECT` while the write overlay is on.** FatFS (`ff.c:3408, 3424, 5940,
  6420`) refuses writes with `FR_WRITE_PROTECTED` before calling `disk_write` if it is set. `host_diskio.cpp` returns 0
  while the image's fd stays `O_RDONLY`; every `disk_write` goes to the process's in-memory sector overlay. (E3)
- **The firmware's boot writes land in the overlay.** With no `SETTINGS/MIDIDevices.XML`, `readDevicesFromFile` calls
  `f_mkdir("SETTINGS")` and `f_rename`; they reach `disk_write` and the overlay, never the card folder. (G12)
- **Hold `currentlyAccessingCard` across a modelled read.** The Perform spike's `host_diskio.c` didn't, so during a
  read wait (`sdRoutineLock`) the scheduler's "load clusters" task (`deluge.cpp:603`, `RESOURCE_NONE`, guarded only by
  `if (currentlyAccessingCard) return;` at `audio_file_manager.cpp:1273`) and `RESOURCE_SD` tasks could run inside
  `yieldWithTimeout()` and re-enter `disk_read_without_streaming_first()` for a 64-sector cluster read. The nested call
  overwrote the static `cardDoneAt` and spun in `yieldingRoutineWithTimeoutForSD`'s `if (sdRoutineLock)` branch
  (`deluge.cpp:974-981`) for `300 + 64 * 40 = 2860 µs` without running the audio routine, against a 2902.5 µs SSI ring:
  a DMA overrun. `host_diskio.cpp` holds the flag across the transfer and freezes `E259`/`E258` on nested access, as
  `firmware/src/RZA1/diskio.c:196-210, 245-256` does. (E3)
- **Overwriting one overlay file doesn't grow the overlay.** `createXMLFile(…, mayOverwrite=true)` opens with
  `FA_CREATE_ALWAYS`, which frees the old cluster chain and sets FatFS's allocation hint just before it (`ff.c`'s "Reuse
  the cluster hole"), so the rewrite takes the same clusters. `test_editor --engine` writes `_ENGINE/EDITOR.XML` 1000
  times and checks the overlay's sector count stays at what it was after 5. (E44)

## Child processes

- **The Engine's spawns pass `POSIX_SPAWN_CLOEXEC_DEFAULT`.** `pipe()` then `fcntl(FD_CLOEXEC)` leaves a moment in
  which another thread's spawn inherits the pipe (and holds its read end's poll open while the child lives). Both
  spawns (`card_image.cpp`'s `detail::runProcess`, `pieces_handler.cpp`'s `detail::spawnChild`) close every fd their
  file actions don't name: stdin `/dev/null`, stdout/stderr dup2'd from the pipes, and a worker's stderr kept with
  `posix_spawn_file_actions_addinherit_np` (serve's log). `addinherit_np` of a closed fd fails the spawn with EBADF,
  but fd 2 is never closed there: if serve's stderr was, `spawnChild`'s `pipe()` took fd 2. The test runs `/bin/ls
  /dev/fd` as the child (`test_storage --unit`, `test_protocol_unit`). Every other fd serve opens (the listening and
  client sockets too) is close-on-exec. (E15, E33)
