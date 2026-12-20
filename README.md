<p align="center">
  <img src="docs/images/icon.png" width="112" alt="ZExp">
</p>

<h1 align="center">ZExp</h1>

<p align="center">
  <strong>在 Mac 上浏览文件、核对 Git 变更、打开终端。</strong><br>
  用 Swift 和 AppKit 构建的原生 macOS 文件管理器
</p>

<p align="center">
  <a href="https://github.com/zzandww/ZExp/releases/download/v1.2.1/ZExp-1.2.1-arm64.dmg"><img src="docs/images/download.svg" width="270" alt="下载 ZExp 1.2.1 for Mac"></a><br>
  <strong>Apple 芯片 · macOS 14 及以上 · DMG · 3.7 MB</strong><br>
  <a href="https://github.com/zzandww/ZExp/releases">全部版本与校验文件</a>
</p>

<p align="center"><sub>此版本为临时签名，未经 Apple 公证，macOS 可能阻止首次打开。</sub></p>

<p align="center">
  <a href="README.en.md">English</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="docs/guide.zh-CN.md">使用手册</a> ·
  <a href="#常用快捷键">快捷键</a>
</p>

![ZExp 文件窗口，左侧是目录树，中间是带 Git 状态的文件列表，顶部保留可编辑的地址栏](docs/images/explorer.png)

打开一个代码项目，哪些目录有改动、哪些文件已经暂存、这次提交到底包含什么？ZExp 把这些信息放在浏览文件时就能看到的位置。进入普通目录时，Git 工具栏会自动收起。

## 快速开始

**直接安装**　[下载 DMG](https://github.com/zzandww/ZExp/releases/download/v1.2.1/ZExp-1.2.1-arm64.dmg)，打开磁盘映像，将 **ZExp** 拖进 **Applications（应用程序）**，再推出磁盘映像。下载版仅适用于 Apple 芯片，无需安装 Xcode 即可浏览文件。使用 Git 功能需要本机有可用的 Git。

### 从源码构建

运行需要 **macOS 14 或更高版本**。从源码构建需要 Xcode 26 工具链、macOS 26 SDK 和 Git。当前版本在 Apple 芯片的 Mac 上验证过，界面为简体中文。

在终端执行以下命令。如果已经下载源码，进入项目根目录，从第三行开始执行。

```sh
git clone https://github.com/zzandww/ZExp.git
cd ZExp
./build.sh
open ZExp.app
```

第一次构建会下载固定版本的 [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm/tree/v1.99.6)，并在项目目录生成 `ZExp.app`。日常使用可以把它拖到「应用程序」。应用采用本机临时签名，普通目录无需开启完全磁盘访问权限。

## 用一次提交认识 ZExp

### 1. 找到要改的文件

按 **⌘L** 粘贴项目路径，或点地址栏里的任一级目录。左侧可以展开目录树，上方可以把源码、文档和测试目录分别放在标签页里。用 **⌘P** 预览选中的文件，按住 **⌥** 拖到另一个标签页即可复制。

想知道构建产物占了多少空间？在「显示」里开启「显示文件夹大小」，等统计完成后点击大小列排序。此选项默认关闭。

### 2. 区分工作区和暂存区

按 **⇧⌘G** 打开变更窗口。下面的示例中，仓库有 6 个文件发生变化，只有搜索逻辑和测试文件已经暂存。选中一个文件即可核对行号和增删内容，也可以按路径筛选后批量暂存。

![深色模式下的 Git 变更窗口，暂存区和工作区分别显示，右侧预览搜索逻辑的改动](docs/images/changes.png)

- **同一个文件出现两次？** 暂存后又改过它。分别点击两处，可以看到准备提交的版本和之后补做的修改。
- **不想跟踪生成目录？** 右键文件或文件夹，选择「添加到 .gitignore…」。确认后才会向仓库根目录追加规则，已经被 Git 跟踪的文件仍会继续跟踪。
- **需要跑一遍测试？** 点「终端」，在当前目录启动 zsh。面板收起后，已启动的会话继续运行。

### 3. 核对本次提交

点击「提交」，逐个查看全部已暂存文件的差异，填写标题和可选说明。确认窗口会显示目标分支。按 **⌘↩** 创建本地提交，若暂存内容在核对期间发生变化，ZExp 会提示重新检查。

![提交确认窗口，列出两个待提交文件、逐行差异、标题和详细说明](docs/images/commit.png)

推送是单独一步。可以先切换或创建分支、获取远端分支，再核对推送目标。拉取仅允许快进，推送不使用强制覆盖。远端操作沿用本机 Git 凭据和 SSH 配置。

## 常用快捷键

| 操作 | 快捷键 |
| --- | --- |
| 编辑路径 / 筛选当前目录 | ⌘L / ⌘F |
| 后退 / 前进 / 上一级 | ⌘[ / ⌘] / ⌘↑ |
| 新建 / 关闭标签页 | ⌘T / ⌘W |
| 显示隐藏项目 | ⇧⌘. |
| 切换预览 | ⌘P |
| 打开 Git 变更 | ⇧⌘G |
| 显示或收起终端 | Control + 反引号 |

## 构建与反馈

[使用手册](docs/guide.zh-CN.md) 介绍了拖放、目录统计、权限、Git 同步和测试方法。测试会在临时目录创建本地仓库和模拟远端，不会向 GitHub 推送。

如果遇到问题，欢迎在 [Issues](https://github.com/zzandww/ZExp/issues) 中附上 macOS 版本、复现步骤和预期结果。分享截图或终端输出前，请遮住私人路径、账号和访问令牌。

感谢 [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 提供终端模拟组件。构建脚本将其许可证一起放入应用资源目录。
