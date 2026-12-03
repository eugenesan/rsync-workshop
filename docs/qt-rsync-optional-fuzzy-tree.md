# Prompt for the qt-rsync developer session: optional support for patched rsync

> **Purpose:** This is a task brief for integrating the patched rsync backend
> into qt-rsync. The feature is now a single safe option, **`--fuzzy-tree`**.
> The historical `--detect-renamed`, `--detect-renamed-lax` and
> `--detect-moved` options and their "lax" behavior have been dropped.
>
> Companion docs in this project: `FUZZY-TREE-OPTIONS.md` (semantics),
> `EXTENSIVE-TESTING-PLAN.md` (test plan), `WORK-DIRECTORIES.md` (scratch
> trees), `PORT-NOTES.md` (history/verification).

## 1. What the patched rsync provides

| Property | Behavior |
|---|---|
| Option | `--fuzzy-tree` (regular long option, boolean) |
| Search scope | **whole destination tree**, not just the new file's directory |
| Matching | size+mtime; whole-file checksum with `-c`; name similarity for moved-and-edited files |
| Use of candidate | **delta basis only** — the delta algorithm always verifies the data; no file is adopted unverified |
| Staging | partial-dir (`.~tmp~` by default, or `--partial-dir=DIR`) |
| Hard-link safety | hard link to the old file only with `--delete-before`/`--delete-during`; otherwise a private copy is staged, so a surviving old file and its backup are never modified in place |
| Conflicts | `--inplace` and `--append` are rejected by rsync with an error naming `--fuzzy-tree` |
| Interaction with `--fuzzy` | both can be used; a staged tree basis takes precedence, local fuzzy remains the fallback |

The patched binary still reports rsync `3.5.2`, protocol 33 — **`rsync --version`
cannot detect the patch**. `rsync --help` does contain `--fuzzy-tree` because
the option is documented in `rsync.1.md`, from which help is generated.

## 2. Cross-version behavior (verified empirically)

rsync forwards the option to its remote server from `server_options()` only
under `if (am_sender)` — i.e. **only when the local side is the file-list
sender (push)**. In a pull the local side is the receiver and does all the work
itself.

| Local client | Remote | Direction | Result |
|---|---|---|---|
| patched | patched | push (`local → remote`) | Works; option forwarded and accepted |
| patched | patched | pull (`remote → local`) | Works; option not forwarded, local receiver does the work |
| patched | unpatched | push, remote shell | **Fails**, no transfer: `on remote machine: --fuzzy-tree: unknown option`, server rc 1, client rc **12** |
| patched | unpatched | push, daemon | **Fails**: same message, client rc **4** |
| patched | unpatched | pull | **Works** — verified with >1000 files and incremental recursion active |
| unpatched | patched | any direction | Client rejects the option locally; plain transfer works, feature unavailable |
| patched | patched | local (`src/ dst/`) | Works |

qt-rsync currently does not support daemon syntax (`endpointParseError()`
rejects `host::module` in `src/core/Profile.cpp:77-79`), so only the SSH path
matters in practice.

**Consequence:** local capability alone suffices for pull; push additionally
requires the remote side to be patched. Never add the flag based only on local
capability — that would break all pushes to ordinary rsync servers.

## 3. Capability detection design

### 3.1 Local probe

Run `<rsync> --help` and cache the result keyed by the configured binary
identity (resolved path plus `QFileInfo` size + mtime, so replacing the binary
invalidates the cache). Capability = literal string `--fuzzy-tree` in the
output. Cheap, side-effect free, no privileges. An optional empty-dir
`--fuzzy-tree --dry-run` can confirm, but the help probe is sufficient.

### 3.2 Remote probe (push only)

For SSH remotes, probe `ssh <host> <rsync> --help` through the same transport
used for real transfers and grep for `--fuzzy-tree`. If impractical, do a
dry-run push of an empty temp directory to a scratch remote path and inspect
stderr for the `unknown option` signature. `--dry-run` guarantees no writes.
Inconclusive ⇒ "not capable" in Auto mode.

### 3.3 Runtime decision

```
canUseFuzzyTree =
    localCapable
 && (direction == PULL || remoteCapable)
 && preference != Disabled
 && !profile.transfer.inplace      // rsync rejects this pair
```

### 3.4 Fallback / safety net

If an rsync process exits with **12 or 4 and stderr contains `unknown option`
naming `--fuzzy-tree`**, retry once with the flag removed and show a one-time
message ("Remote rsync does not support tree-basis detection; repeated without
it"). Never retry on other errors, and never retry a write-capable sync unless
the failure is known to precede any transfer. `explainRsyncExit()` in
`src/core/Command.cpp:265-280` maps 12 but not 4, so key on the stderr
signature, not the code alone.

### 3.5 UI policy

One tri-state preference: **Auto / Enabled / Disabled** (default `Auto` or
`Disabled` for a conservative first release). Show the capability result as a
status label/tooltip ("requires patched rsync on both sides when pushing").
No risky variant exists in rsync, so no extra UI is needed. Disable the
preference when `profile.transfer.inplace` is set.

## 4. Output and parser impact

The patch performs **no `rename()` syscall on the destination tree**. It stages
a basis file in the partial-dir; rsync applies the delta in place to that
staged file and renames it into the new path. The new file is itemized with the
existing `>f+++++++++` code; a deleted old file uses the existing `*deleting  `
code. Both are already understood by `core::Parser::isItemizedCode()`
(`src/core/Parser.cpp:29`), so **no itemized-record parsing change is needed**.

An informational line is emitted at COPY info level ≥ 1 (`-vv` or
`--info=copy1`):

```
found tree basis: <old-relative-path> => <new-relative-path>
```

It is a plain `FINFO` line on stdout (stderr with `--msgs2stderr`), not an
itemized record. qt-rsync's current arguments
(`--itemize-changes --info=progress2 --stats --out-format=…`, no `-v`) do not
emit it. Lines without the `|qpy-rsync|` separator are already ignored and
collected into `ParseResult::diagnostics` (`src/core/Parser.cpp:80-84`,
`:488-493`), so adding `--info=copy1` cannot break parsing. If the GUI wants to
surface moves, match `^found tree basis: (.+) => (.+)$` as advisory UI only;
the itemized changes and tree comparison remain authoritative. Paths are
relative to the transfer root and may be UTF-8, e.g.
`found tree basis: oldroot/level1/βήτα.dat => newroot/level1/βήτα.dat`.

`--fuzzy` and `--fuzzy-tree` coexist: a tree basis wins over the local fuzzy
candidate. qt-rsync currently forces `--delete-after` when `--fuzzy` is set
(`src/core/Command.cpp:~46-57`); that can be kept as-is — it is not required
for tree-basis safety.

## 5. Concrete qt-rsync insertion points

Qt-rsync is CMake-only, C++20, `AUTOUIC OFF`; widgets are built in C++. There
is no existing rsync capability probe.

- **New core helper:** `src/core/RsyncCapabilities.h/.cpp`, added to
  `qt_rsync_core` (`CMakeLists.txt:40-51`). Use the synchronous QProcess pattern
  from `ExternalTools.cpp:204-215` and `resolveRsyncProgram()`
  (`Command.cpp:85-108`). Keep it QSettings-free (`docs/code-map.md:74`).
- **Command construction:** pass a capability struct through the `build*Spec()`
  signatures (`Command.h:43-61`). Add `--fuzzy-tree` in `commonArguments()`
  (`Command.cpp:19-71`, next to `--checksum` at ~35 and `--fuzzy` at ~44), but
  apply it only to `buildSyncSpec()` (`Command.cpp:242-245`); compare/verify
  specs should keep stable output. Update call sites `MainWindow.cpp:1914,
  2062, 2289, 2328, 2480, 2639, 2761, 2886, 2935, 2940, 2953, 3369` and the
  preview at `SyncDialog.cpp:175-176`.
- **Direction:** `EndpointKind` in `Profile.h:10`; push =
  `destination.kind == Ssh`, pull = `source.kind == Ssh`. Reuse
  `hasRemoteEndpoint()` (`Command.cpp:14-17`) and `remoteShellArgument()`
  (`Command.cpp:79-83`).
- **Settings:** Advanced tab `SettingsDialog.cpp:403-422` after
  `rsyncProgram_`; `settings.value/save` with an `advanced/` key (routed to
  config INI by `Storage.cpp:180-193`); defaults in `SettingsDialog.cpp:556-575`.
  **Gotcha:** `MainWindow.cpp:901-912` does not even reload
  `advanced/rsync_program` after Settings is accepted — add explicit reload.
- **Fallback:** `MainWindow::onCompareFinished()` failure branch
  (`MainWindow.cpp:2128-2134`), `onOperationFinished()` (`:3023-3052`), single
  launch point `startRsyncProcess()` (`:3625-3631`), one-shot guard flag.
- **Tests:** `tests/test_core.cpp` cases near :857/:870/:910/:927 for argv per
  direction/capability; `tests/test_ui.cpp` `FakeRsync` (`:96-117`) emitting
  `on remote machine: --fuzzy-tree: unknown option` with rc 12; use a QComboBox
  to avoid changing the "exactly 9 checkboxes" assertion at
  `test_ui.cpp:567`. Update case counts in `docs/testing.md`, `decisions.md`,
  `bootstrap.md`, plus `code-map.md`, `README.md:319-340`, `CHANGELOG.md`.

## 6. Testing setup available in this project

| Item | Path |
|---|---|
| Built 3.5.2 source tree + binary | `build/rsync-3.5.2+ds1/rsync` |
| Built master (4.0.0) source tree + binary | `build/rsync-4.0.0+ds1/rsync` |
| Build script | `./build.sh <3.5.2+ds1|master> [--test] [--deb] [--clean]` |
| Fixture generator | `tests/make-fixtures.py` (dense `/dev/urandom` by default, `--sparse` for smoke tests, ≤1 GiB) |
| Test plan | `docs/extensive-testing-plan.md` |
| Patches | `patches/rsync-3.5.2-fuzzy-tree.patch`, `patches/rsync-4.0.0-fuzzy-tree.patch` |

Typical loop:

```sh
./build.sh 3.5.2+ds1 --test          # or: ./build.sh master --test
ROOT=$(tests/make-fixtures.py --size-mb 8 dir-move moved-edited | \
       tail -2 | head -1 | cut -d= -f2)
build/rsync-3.5.2+ds1/rsync -a --no-whole-file --fuzzy-tree --info=copy1 --stats \
    "$ROOT/dir-move/src/" "$ROOT/dir-move/dst/"
```

Then in qt-rsync: set Source to `<root>/<scenario>/src`, Destination to
`<root>/<scenario>/dst`, enable the new option once implemented, and verify:
no unexpected `*deleting` entries in no-delete runs, UTF-8 names displayed
correctly, and the destination tree matches the source after the transfer.

## 7. Suggested rollout

1. Add the core capability probe and the single Auto/Enabled/Disabled setting.
2. Add the flag only to sync specs, never compare/verify specs.
3. Add the rc 12/4 + `unknown option` retry fallback.
4. Add core/UI tests, then enable the option in Auto mode after the probes are
   verified against both patched and unpatched rsync peers.
