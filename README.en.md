<p align="center">
  <img src="docs/images/icon.png" width="112" alt="ZExp">
</p>

<h1 align="center">ZExp</h1>

<p align="center">
  <strong>A native macOS file manager with transparent compression, Git and a terminal</strong><br>
  Built with Swift and AppKit
</p>

<p align="center">
  <a href="https://github.com/zzandww/ZExp/releases/download/v1.3/ZExp-1.3-arm64.dmg"><img src="docs/images/download-en.svg" width="270" alt="Download ZExp 1.3 for Mac"></a><br>
  <strong>Apple silicon · macOS 14+ · DMG · 3.7 MB</strong><br>
  <a href="https://github.com/zzandww/ZExp/releases">All downloads &amp; checksums</a>
</p>

<p align="center"><sub>Ad hoc signed and not notarized by Apple. macOS may block launch.</sub></p>

<p align="center">
  <a href="README.md">简体中文</a> ·
  <a href="#transparent-compression">Transparent compression</a> ·
  <a href="#build-and-run">Build and run</a> ·
  <a href="#review-changes">Review changes</a>
</p>

![ZExp showing a sample project, its directory tree and Git status for each file and folder](docs/images/explorer.png)

Open a project to see which folders contain changes, which files are staged, and which branch you are on. The Git toolbar disappears when you leave the repository.

## Transparent compression

Select files or folders, then right-click **透明压缩…**. Files keep their names and paths and open as usual. ZExp verifies each candidate and replaces the original only when the compressed copy saves space. No ZIP archive is created.

![The blue badge marks a transparently compressed file. The Size column shows its logical length.](docs/images/compression.png)

The sample log contains repeated text. Its logical length stayed at 1,800,000 bytes while its allocation fell from about 1.8 MB to 16 KB. Savings depend on the content. Hover over the size of a badged file to see its allocation.

- Folder operations include existing hidden files. New files are unaffected. **停止** stops further processing and keeps completed changes.
- Use **还原透明压缩…** to restore ordinary storage. Close active editors before either operation and allow space for a temporary copy.
- Local APFS and HFS+ volumes are supported. ZExp skips packages, links, `.git`, cloud placeholders and files that would not benefit.

## Install

[Download the DMG](https://github.com/zzandww/ZExp/releases/download/v1.3/ZExp-1.3-arm64.dmg), open it, drag **ZExp** to **Applications**, then eject the disk image. The download is for Apple silicon only. The app interface is in Simplified Chinese.

## Build and run

ZExp targets macOS 14 and later. Building requires Git, the Xcode 26 toolchain and the macOS 26 SDK. The app has been tested on Apple silicon.

```sh
git clone https://github.com/zzandww/ZExp.git
cd ZExp
./build.sh
open ZExp.app
```

The first build fetches a pinned version of [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm/tree/v1.99.6). The script builds and signs the app locally and bundles the SwiftTerm license. You can drag the resulting app into Applications. Full Disk Access is optional and extends the reach of commands run in the embedded terminal.

## Browse a project

- Press **⌘L** to type a path or click a folder in the address bar. **⌘F** filters the current folder by name.
- The tab bar hides when only one tab is open. Open tabs with **⌘T**, preview a file with **⌘P**, or hold **Option** while dragging between tabs to copy files.
- Enable folder sizes under **显示 → 显示文件夹大小** to sort by size. A ≥ sign indicates a partial total. App bundle sizes are calculated even when folder sizes are off.
- Press **Control + backtick** to open a zsh session in the current directory. Hiding the panel keeps the session running.

## Review changes

Press **⇧⌘G** to open the changes window. In this example, six files have changed, but only the search implementation and its tests are staged. Select a file to inspect the diff. If a file has both staged and unstaged edits, each version appears in its own group.

![Dark mode showing the staged search implementation alongside the working tree](docs/images/changes.png)

Select a file or folder and click **忽略** to preview an exact path rule for the root `.gitignore`. Adding a rule leaves tracked files and the index intact.

Click **提交** to review the entire index, including changes staged in other tools. Enter a subject and an optional description, then press **⌘↩** to commit locally. ZExp checks the branch and staged changes again before committing.

![Commit review with the target branch, staged files, diff and commit message](docs/images/commit.png)

Pushing is a separate action. ZExp supports branch creation and switching, fast-forward pulls, and ordinary pushes using your existing Git and SSH configuration. Run Git actions only in repositories you trust, as Git may execute hooks.

## Run the tests

The tests use temporary directories and a local bare repository for remote operations.

```sh
swiftc Tests.swift Git.swift Transfer.swift ChangeTree.swift GitIgnore.swift Compression.swift -o /tmp/zexp-tests
/tmp/zexp-tests
```

Please include your macOS version and steps to reproduce when [reporting an issue](https://github.com/zzandww/ZExp/issues). Remove private paths and credentials from screenshots and terminal output.
