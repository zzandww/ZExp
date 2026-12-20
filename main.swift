import AppKit
import Quartz

let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser
let ws = NSWorkspace.shared
let dateFormat: DateFormatter = {
    let d = DateFormatter()
    d.dateFormat = "yyyy/MM/dd  HH:mm"
    return d
}()
struct Entry {
    let url: URL
    let folder: Bool
    let package: Bool
    let compressedBytes: Int64?
    let date: Date
    let bytes: Int
    let kind: String
    var name: String { url.lastPathComponent }
    init(_ u: URL) {
        url = u
        let v = try? u.resourceValues(forKeys: Set(keys))
        folder = v?.isDirectory == true && v?.isPackage != true
        package = (v?.isDirectory == true && v?.isPackage == true) ||
            (v?.isSymbolicLink == true && u.pathExtension.lowercased() == "app" &&
                (try? u.resolvingSymlinksInPath().resourceValues(forKeys:[.isPackageKey]).isPackage) == true)
        compressedBytes = v?.isRegularFile == true ? TransparentCompression.allocatedIfCompressed(u) : nil
        date = v?.contentModificationDate ?? .distantPast
        bytes = v?.fileSize ?? -1
        kind = folder ? "文件夹" : v?.localizedTypeDescription ?? "文件"
    }
}
let keys: [URLResourceKey] = [.isDirectoryKey,.isPackageKey,.isRegularFileKey,.isSymbolicLinkKey,.contentModificationDateKey,.fileSizeKey,.localizedTypeDescriptionKey]

func label(_ s:String, _ size:CGFloat = 13) -> NSTextField {
    let l = NSTextField(labelWithString:s)
    l.font = .systemFont(ofSize:size)
    l.lineBreakMode = .byTruncatingMiddle
    l.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    return l
}
func row(_ views:[NSView], gap:CGFloat = 8) -> NSStackView {
    let r = NSStackView(views:views)
    r.spacing = gap
    r.alignment = .centerY
    return r
}
func fill(_ child:NSView,_ parent:NSView,_ x:CGFloat = 0,_ y:CGFloat = 0) {
    parent.addSubview(child)
    child.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([child.leftAnchor.constraint(equalTo:parent.leftAnchor,constant:x),
        child.rightAnchor.constraint(equalTo:parent.rightAnchor,constant:-x),
        child.topAnchor.constraint(equalTo:parent.topAnchor,constant:y),
        child.bottomAnchor.constraint(equalTo:parent.bottomAnchor,constant:-y)])
}
func line(_ vertical:Bool = false) -> NSView {
    let b = NSBox()
    b.boxType = .separator
    if vertical { b.heightAnchor.constraint(equalToConstant:20).isActive = true }
    return b
}
class Button:NSButton {
    var run:()->Void = {}
    init(_ symbol:String,_ title:String,_ tip:String = "",_ action:@escaping ()->Void) {
        super.init(frame:.zero)
        self.title = title.isEmpty ? "" : "  "+title
        toolTip = tip.isEmpty ? title : tip
        run = action
        image = NSImage(systemSymbolName:symbol,accessibilityDescription:toolTip)
        imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        bezelStyle = .accessoryBarAction
        showsBorderOnlyWhileMouseInside = true
        target = self
        self.action = #selector(press)
        heightAnchor.constraint(equalToConstant:29).isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant:30).isActive = true
    }
    required init?(coder:NSCoder){ fatalError() }
    @objc func press(){run()}
}
final class Grid:NSTableView {
    weak var owner: Explorer?
    override func menu(for event:NSEvent)->NSMenu? {
        let index = row(at:convert(event.locationInWindow,from:nil))
        if index < 0 { deselectAll(nil) }
        else if !selectedRowIndexes.contains(index) { selectRowIndexes([index],byExtendingSelection:false) }
        window?.makeFirstResponder(self)
        return owner?.context()
    }
    override func keyDown(with event:NSEvent) {
        guard let owner else {return}
        switch event.keyCode {
        case 36,76: owner.openSelected()
        case 120: owner.rename()
        case 51: owner.up()
        case 96: owner.refresh()
        default: super.keyDown(with:event)
        }
    }
}
@MainActor final class Explorer:NSObject,NSApplicationDelegate,NSWindowDelegate,NSTableViewDataSource,NSTableViewDelegate,NSSearchFieldDelegate,NSMenuItemValidation {
    struct Tab {
        var url:URL
        var back:[URL] = []
        var forward:[URL] = []
        var query = ""
    }
    var tabs = [Tab(url:home)], active = 0
    let tabStrip = TabStrip(), folderTree = FolderTree()
    lazy var newTabButton = Button("plus","", "新建标签页 (⌘T)") { [weak self] in self?.newTab() }
    let preview = QLPreviewView(frame:.zero,style:.normal)!
    let detail = label("",12)
    let previewPane = NSStackView(), previewHint = NSStackView()
    let gitBar = NSStackView(), branch = label("",12)
    var repo:Repo?, codes = [String:String]()
    var gitSurface = NSView(), previewSurface = NSView()
    var gitID = 0
    var compressionProgress:Progress?
    lazy var stopCompression = Button("stop.circle","停止","停止处理后续文件"){[weak self] in self?.cancelCompression()}
    var progressText = ""
    var changesPanel:ChangesPanel?
    let console = Console()
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1290,height:760),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
    let grid = Grid(), search = NSSearchField(), path = NSPathControl(), address = NSTextField()
    let status = label("",12), space = label("",12), empty = label("",14)
    var current = home, back = [URL](), forward = [URL]()
    var files = [Entry](), visible = [Entry]()
    var buttons = [String:Button]()
    private var compactActions = [Button]()
    private var fullToolbarWidth:CGFloat = 0
    var generation = 0, busy = false
    var showFolderSizes = UserDefaults.standard.bool(forKey:"showFolderSizes")
    var sizes = [URL:FolderSize](),sizeJobs = [URL:BlockOperation]()
    var sizeEpoch = 0
    let sizeQueue:OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .utility
        q.maxConcurrentOperationCount = 2
        return q
    }()
    var hidden = false
    var cutCount:Int?
    var selected:[Entry] { grid.selectedRowIndexes.compactMap{ visible.indices.contains($0) ? visible[$0] : nil } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { !busy }
    func applicationDidFinishLaunching(_ notification:Notification) {
        applyAppearance()
        menus()
        Theme.backdrop(window)
        window.title = "ZExp"
        window.minSize = NSSize(width:1070,height:515)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("Explorer")
        window.center()
        // Only the right column participates in the tab, Git and terminal layout.
        let sidebar = Theme.sidebar(folderTree.build(self))
        let root = NSStackView()
        root.orientation = .vertical
        root.spacing = 5
        let columns = row([sidebar,root],gap:9)
        fill(columns,window.contentView!,9,7)
        for column in [sidebar,root] {
            column.heightAnchor.constraint(equalTo:columns.heightAnchor).isActive = true
        }
        func add(_ v:NSView,_ height:CGFloat = 0,_ inset:CGFloat = 0) {
            root.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo:root.widthAnchor,constant:-2*inset).isActive = true
            if height > 0 {v.heightAnchor.constraint(equalToConstant:height).isActive = true}
        }
        func button(_ icon:String,_ title:String,_ tip:String,_ f:@escaping ()->Void)->Button {
            let b = Button(icon,title,tip,f)
            b.font = .systemFont(ofSize:12.5)
            buttons[title.isEmpty ? tip:title] = b
            return b
        }
        path.target = self
        path.action = #selector(pathClick)
        path.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        address.isHidden = true
        address.delegate = self
        address.target = self
        address.action = #selector(enterPath)
        address.lineBreakMode = .byTruncatingHead
        search.placeholderString = "搜索当前文件夹"
        search.delegate = self
        search.widthAnchor.constraint(equalToConstant:228).isActive = true
        func navigation(_ icon:String,_ title:String,_ action:@escaping ()->Void)->Button {
            let b = button(icon,"",title,action)
            b.image = b.image?.withSymbolConfiguration(.init(pointSize:15,weight:.medium))
            b.contentTintColor = .labelColor
            return b
        }
        let history = row([navigation("chevron.left","后退",goBack),
                           navigation("chevron.right","前进",goForward)],gap:3)
        let historyBar = Theme.surround(history,color:Theme.glassBase,amount:0.5,radius:17,inset:5,vertical:2,glass:true)
        let parent = navigation("chevron.up","上一级",up)
        let refreshButton = navigation("arrow.clockwise","刷新",refresh)
        let edit = button("pencil","","输入路径 (⌘L)",editPath)
        edit.contentTintColor = .secondaryLabelColor
        for view in [path,address] {
            view.setContentHuggingPriority(.init(100),for:.horizontal)
            view.setContentCompressionResistancePriority(.init(200),for:.horizontal)
        }
        path.isEditable = false
        path.backgroundColor = .clear
        path.controlSize = .regular
        path.font = .systemFont(ofSize:13,weight:.medium)
        address.isBezeled = false
        address.drawsBackground = false
        address.focusRingType = .none
        address.font = .systemFont(ofSize:13)
        let location = row([path,address,edit,refreshButton],gap:2)
        let locationBar = Theme.surround(location,color:.textBackgroundColor,amount:0.82,radius:16,inset:9,vertical:2)
        let nav = row([historyBar,parent,locationBar,search,newTabButton],gap:8)
        search.controlSize = .large
        add(nav,40,4)
        let commands = row([button("folder.badge.plus","新建文件夹","",newFolder),line(true),
            button("scissors","剪切","",cut),button("doc.on.doc","复制","",copyFiles),
            button("doc.on.clipboard","粘贴","",paste),button("pencil.line","重命名","",rename),
            button("trash","删除","移到废纸篓",trash),line(true),
            button("square.and.arrow.up","在访达中显示","",reveal),NSView(),
            button("terminal","终端","显示或隐藏内嵌终端 (⌃`)",toggleTerminal),button("star","收藏","收藏或取消收藏当前目录",pin),
            button("sidebar.right","预览","切换预览面板",togglePreview),
            button("eye","隐藏项目","显示或隐藏以点开头的文件",toggleHidden)],gap:6)
        compactActions = ["剪切","复制","粘贴","重命名","删除","在访达中显示"].compactMap{buttons[$0]}
        for action in compactActions {
            action.setAccessibilityLabel(action.toolTip)
            action.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        }
        fullToolbarWidth = commands.fittingSize.width
        commands.setClippingResistancePriority(.defaultLow,for:.horizontal)
        add(commands,32,9)
        add(tabStrip,31,2)
        gitBar.spacing = 9
        gitBar.addArrangedSubview(button("arrow.triangle.branch","分支","切换、创建或获取分支",branches))
        branch.font = .systemFont(ofSize:12,weight:.medium)
        branch.textColor = .secondaryLabelColor
        gitBar.addArrangedSubview(branch)
        gitBar.addArrangedSubview(NSView())
        for b in [button("arrow.down","拉取","Git Pull · 仅快进",pull),
                  button("arrow.up","推送","Git Push · 推送当前分支",push),line(true),
                  button("rectangle.split.2x1","变更","查看工作区和暂存区差异",diff),
                  button("plus.circle","暂存","暂存所选项目",stage),
                  button("minus.circle","取消暂存","取消所选项目的暂存",unstage),
                  button("checkmark.circle","提交","提交仓库中全部已暂存的更改",commit)] {
            gitBar.addArrangedSubview(b)
        }
        gitSurface = Theme.surround(gitBar,color:Theme.panel,amount:0.58,radius:9,inset:9)
        buttons["提交"]?.contentTintColor = .controlAccentColor
        add(gitSurface,35)
        gitSurface.isHidden = true
        drawTabs()
        let pane = NSScrollView()
        pane.autohidesScrollers = true
        pane.hasVerticalScroller = true
        pane.hasHorizontalScroller = true
        pane.scrollerStyle = .overlay
        pane.documentView = grid
        grid.owner = self
        grid.style = .inset
        grid.usesAlternatingRowBackgroundColors = true
        grid.backgroundColor = .textBackgroundColor
        grid.rowHeight = 30
        grid.intercellSpacing = NSSize(width:10,height:1)
        grid.allowsMultipleSelection = true
        grid.allowsColumnReordering = false
        grid.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for (i,title) in ["名称","修改日期","类型","大小","Git"].enumerated() {
            let c = NSTableColumn(identifier:.init(String(i)))
            c.title = title
            c.width = [270,136,92,82,71][i]
            c.minWidth = i == 0 ? 105 : 59
            c.sortDescriptorPrototype = NSSortDescriptor(key:String(i),ascending:true)
            if i == 4 { c.isHidden = true }
            grid.addTableColumn(c)
        }
        grid.sortDescriptors = [grid.tableColumns[0].sortDescriptorPrototype!]
        grid.delegate = self
        grid.dataSource = self
        setupDrag()
        grid.target = self
        grid.doubleAction = #selector(doubleClick)
        previewPane.orientation = .vertical
        previewPane.spacing = 10
        previewPane.widthAnchor.constraint(equalToConstant:238).isActive = true
        let title = label("文件预览",13)
        title.font = .systemFont(ofSize:13,weight:.semibold)
        let eye = NSImageView(image:NSImage(systemSymbolName:"rectangle.on.rectangle.angled",accessibilityDescription:nil)!)
        eye.contentTintColor = .secondaryLabelColor
        previewPane.addArrangedSubview(row([eye,title]))
        detail.textColor = .secondaryLabelColor
        let stage = NSView()
        previewPane.addArrangedSubview(stage)
        stage.widthAnchor.constraint(equalToConstant:222).isActive = true
        fill(preview,stage)
        let hint = NSImageView(image:NSImage(systemSymbolName:"doc.viewfinder",accessibilityDescription:nil) ?? NSImage(systemSymbolName:"doc",accessibilityDescription:nil)!)
        hint.symbolConfiguration = .init(pointSize:34,weight:.light)
        hint.contentTintColor = .tertiaryLabelColor
        let hintText = label("选择文件以预览",12)
        hintText.textColor = .secondaryLabelColor
        previewHint.orientation = .vertical
        previewHint.spacing = 9
        previewHint.addArrangedSubview(hint)
        previewHint.addArrangedSubview(hintText)
        stage.addSubview(previewHint)
        previewHint.translatesAutoresizingMaskIntoConstraints = false
        previewHint.centerXAnchor.constraint(equalTo:stage.centerXAnchor).isActive = true
        previewHint.centerYAnchor.constraint(equalTo:stage.centerYAnchor).isActive = true
        previewPane.addArrangedSubview(detail)
        detail.widthAnchor.constraint(equalToConstant:218).isActive = true
        detail.alignment = .center
        preview.shouldCloseWithWindow = false
        let filesSurface = Theme.surround(pane,color:.textBackgroundColor,amount:1)
        previewSurface = Theme.surround(previewPane,color:Theme.panel,amount:0.68,vertical:12)
        let body = row([filesSurface,previewSurface],gap:7)
        for view in [filesSurface,previewSurface] {view.heightAnchor.constraint(equalTo:body.heightAnchor).isActive = true}
        add(body)
        add(console.panel)
        console.setup(self)
        console.panel.isHidden = true
        empty.textColor = .secondaryLabelColor
        body.addSubview(empty)
        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.centerXAnchor.constraint(equalTo:pane.centerXAnchor).isActive = true
        empty.topAnchor.constraint(equalTo:pane.topAnchor,constant:78).isActive = true
        status.textColor = .secondaryLabelColor
        space.textColor = .secondaryLabelColor
        stopCompression.isHidden = true
        add(row([status,NSView(),space,stopCompression]),29,9)
        window.contentView?.layoutSubtreeIfNeeded()
        updateActionLabels()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        go(URL(fileURLWithPath:UserDefaults.standard.string(forKey:"lastFolder") ?? Bundle.main.bundleURL.deletingLastPathComponent().path,isDirectory:true))
    }
    func windowDidResize(_ notification:Notification){updateActionLabels()}
    private func updateActionLabels(){
        guard let bar = compactActions.first?.superview,bar.bounds.width > 0 else {return}
        let position:NSControl.ImagePosition = bar.bounds.width < fullToolbarWidth ? .imageOnly:.imageLeading
        for button in compactActions where button.imagePosition != position {button.imagePosition = position}
    }
    func numberOfRows(in tableView:NSTableView)->Int { visible.count }
    func tableView(_ tableView:NSTableView,viewFor column:NSTableColumn?,row i:Int)->NSView? {
        let e = visible[i]
        let index = Int(column!.identifier.rawValue)!
        if index == 4 {
            guard let value = codes[e.name] else {return nil}
            let color = ["已暂存":Theme.green,"已修改":Theme.amber,"冲突":Theme.red,"未跟踪":Theme.blue][value] ?? Theme.amber
            return row([ChangeBadge(value,color:color),NSView()])
        }
        if index == 0 {
            let image = NSImageView(image:ws.icon(forFile:e.url.path))
            image.imageScaling = .scaleProportionallyUpOrDown
            image.widthAnchor.constraint(equalToConstant:21).isActive = true
            image.heightAnchor.constraint(equalToConstant:21).isActive = true
            let r = row([image,label(e.name),NSView()])
            r.toolTip = e.name
            if let disk = e.compressedBytes {
                r.addArrangedSubview(ChangeBadge("透明压缩",color:Theme.blue))
                r.toolTip = e.name+" · 占用 "+ByteCountFormatter.string(fromByteCount:disk,countStyle:.file)
            }
            return r
        }
        let l = label(index == 1 ? (e.date == .distantPast ? "" : dateFormat.string(from:e.date)) :
                      index == 2 ? e.kind : sizeText(e),12)
        l.textColor = .secondaryLabelColor
        if index == 3 {
            l.alignment = .right
            if e.folder || e.package,let v = sizes[e.url] {
                l.toolTip = (v.partial ? "部分项目无法读取，已统计 ":"")+"\(v.bytes) 字节"
            } else if let disk = e.compressedBytes {
                l.toolTip = "透明压缩后占用 "+ByteCountFormatter.string(fromByteCount:disk,countStyle:.file)
            }
        }
        return index == 3 ? row([NSView(),l]) : row([l,NSView()])
    }
    func tableViewSelectionDidChange(_ notification:Notification){ update(); showPreview() }
    func tableView(_ tableView:NSTableView,sortDescriptorsDidChange oldDescriptors:[NSSortDescriptor]) { display(keep:true) }
    func update(){
        let n = grid.numberOfSelectedRows
        for name in ["分支","拉取","推送","变更"] {buttons[name]?.isEnabled = !busy && repo != nil}
        for name in ["暂存","取消暂存","提交"] {
            buttons[name]?.isEnabled = !busy && repo != nil && (name == "提交" ? (repo?.staged ?? 0) > 0 : n > 0)
        }
        buttons["收藏"]?.contentTintColor = pins.contains(current.path) ? .systemOrange:nil
        buttons["预览"]?.contentTintColor = previewSurface.isHidden ? nil:.controlAccentColor
        status.stringValue = busy ? (progressText.isEmpty ? "正在处理文件…" : progressText) : "\(visible.count) 个项目" + (n > 0 ? "    |    已选择 \(n) 个项目" : "")
        buttons["后退"]?.isEnabled = !back.isEmpty
        buttons["前进"]?.isEnabled = !forward.isEmpty
        buttons["上一级"]?.isEnabled = current.path != "/"
        for name in ["剪切","复制","删除","重命名","新建文件夹","粘贴"] {
            buttons[name]?.isEnabled = !busy && (["新建文件夹","粘贴"].contains(name) || (name == "重命名" ? n == 1 : n > 0))
        }
        buttons["隐藏项目"]?.contentTintColor = hidden ? .controlAccentColor : nil
    }
    func display(keep:Bool = false) {
        let old = keep ? Set(selected.map{$0.url}) : []
        let q = search.stringValue
        let d = grid.sortDescriptors.first
        visible = files.filter{q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)}.sorted{ a,b in
            if a.folder != b.folder { return a.folder }
            let less:Bool
            switch d?.key {
            case "4" where codes[a.name] != codes[b.name]: less = (codes[a.name] ?? "") < (codes[b.name] ?? "")
            case "1" where a.date != b.date: less = a.date < b.date
            case "2" where a.kind != b.kind: less = a.kind.localizedStandardCompare(b.kind) == .orderedAscending
            case "3":
                let left = self.sizes[a.url]?.bytes ?? Int64(a.bytes)
                let right = self.sizes[b.url]?.bytes ?? Int64(b.bytes)
                if left == right {return a.name.localizedStandardCompare(b.name) == (d?.ascending == false ? .orderedDescending:.orderedAscending)}
                less = left < right
            default: return a.name.localizedStandardCompare(b.name) == (d?.ascending == false ? .orderedDescending:.orderedAscending)
            }
            return d?.ascending == false ? !less : less
        }
        grid.deselectAll(nil)
        grid.reloadData()
        if grid.sortDescriptors.first?.key == "3" {
            for e in visible where e.package || (showFolderSizes && e.folder) {startSize(e,priority:false)}
        }
        grid.selectRowIndexes(IndexSet(visible.indices.filter{old.contains(visible[$0].url)}),byExtendingSelection:false)
        empty.stringValue = visible.isEmpty ? (q.isEmpty ? "此文件夹为空" : "没有匹配的项目") : ""
        update()
    }
    func go(_ u:URL,_ mode:Int = 0) {
        generation += 1
        let id = generation, show = hidden
        address.isHidden = true
        path.isHidden = false
        window.makeFirstResponder(grid)
        status.stringValue = "正在读取…"
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try fm.contentsOfDirectory(at:u,includingPropertiesForKeys:keys,options:show ? []:.skipsHiddenFiles).map(Entry.init) }
            let free = try? u.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity
            DispatchQueue.main.async {
                guard id == self.generation else { return }
                switch result {
                case .failure(let error): self.update(); self.directoryError(error)
                case .success(let entries):
                    if self.current.path != u.path {
                        if mode == -1 { _ = self.back.popLast(); self.forward.append(self.current) }
                        else { self.back.append(self.current); if mode == 1 { _ = self.forward.popLast() } else {self.forward.removeAll()} }
                        self.search.stringValue = ""
                    }
                    self.window.title = u.lastPathComponent
                    self.window.representedURL = u
                    self.current = u
                    if mode == 2 {self.folderTree.reload(restore:true)}
                    else {self.folderTree.reveal(u)}
                    self.path.url = u
                    self.resetSizes()
                    self.files = entries
                    UserDefaults.standard.set(u.path,forKey:"lastFolder")
                    self.tabs[self.active].url = u
                    self.drawTabs()
                    self.codes = [:]
                    self.repo = nil
                    self.loadGit()
                    self.space.stringValue = free.map{ByteCountFormatter.string(fromByteCount:Int64($0),countStyle:.file)+" 可用"} ?? ""
                    self.display(keep:mode == 2)
                    self.showPreview()
                    if mode != 2 && !entries.isEmpty { self.grid.scrollRowToVisible(0) }
                }
            }
        }
    }
    @objc func refresh(){go(current,2)}
    @objc func goBack(){if let u = back.last {go(u,-1)}}
    @objc func goForward(){if let u = forward.last {go(u,1)}}
    @objc func up(){go(current.deletingLastPathComponent())}
    @objc func toggleHidden(){hidden.toggle();refresh()}
    @objc func pathClick(){if let u = path.clickedPathItem?.url {go(u)}}
    @objc func editPath(){
        path.isHidden = true
        address.isHidden = false
        address.stringValue = current.path
        address.selectText(nil)
    }
    @objc func enterPath(){
        let s = (address.stringValue as NSString).expandingTildeInPath
        go(URL(fileURLWithPath:s,isDirectory:true,relativeTo:current).absoluteURL.standardizedFileURL)
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool {
        if control === address && command == #selector(NSResponder.cancelOperation(_:)) {
            address.isHidden = true;path.isHidden = false;window.makeFirstResponder(grid);return true
        }
        return false
    }
    func controlTextDidChange(_ obj:Notification){ if obj.object as? NSSearchField === search {display()} }
    @objc func doubleClick(){ if grid.clickedRow >= 0 {openSelected()} }
    @objc func openSelected(){
        if let e = selected.first { if e.folder {go(e.url)} else {ws.open(e.url)} }
    }
    @objc func reveal(){ ws.activateFileViewerSelecting(selected.isEmpty ? [current]:selected.map{$0.url}) }
    func warn(_ message:String){
        let a = NSAlert()
        a.messageText = "操作未完成"
        a.informativeText = message
        a.runModal()
    }
    func prompt(_ title:String,_ initial:String,branchName:Bool = false)->String? {
        let a = NSAlert()
        a.messageText = title
        let text = NSTextField(frame:NSRect(x:0,y:0,width:340,height:26))
        text.stringValue = initial
        a.accessoryView = text
        a.addButton(withTitle:"确定")
        a.addButton(withTitle:"取消")
        a.window.initialFirstResponder = text
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let value = text.stringValue
        if branchName {return value}
        guard !["",".",".."].contains(value),!value.contains("/") else { warn("请输入有效名称，名称不能包含 /"); return nil }
        return value
    }
    @objc func newFolder(){
        guard !busy, let s = prompt("新建文件夹","新建文件夹") else {return}
        do {try fm.createDirectory(at:current.appendingPathComponent(s),withIntermediateDirectories:false);refresh()} catch {warn(error.localizedDescription)}
    }
    @objc func rename(){
        guard !busy,selected.count == 1,let e = selected.first,let s = prompt("重命名",e.name),s != e.name else {return}
        do {try fm.moveItem(at:e.url,to:current.appendingPathComponent(s));refresh()} catch {warn(error.localizedDescription)}
    }
    func batch(_ urls:[URL],_ operation:@escaping (URL)throws->Void){
        guard !busy,!urls.isEmpty else {return}
        busy = true;update()
        DispatchQueue.global(qos:.userInitiated).async {
            let errors = urls.compactMap{ u -> String? in
                do {try operation(u);return nil} catch {return u.lastPathComponent+" — "+error.localizedDescription}
            }
            DispatchQueue.main.async {
                self.busy = false
                self.refresh()
                if !errors.isEmpty { self.warn(errors.prefix(6).joined(separator:"\n")) }
            }
        }
    }
    @objc func trash(){
        let urls = selected.map{$0.url}
        guard !busy,!urls.isEmpty else {return}
        let a = NSAlert()
        a.messageText = "将 \(urls.count) 个项目移到废纸篓？"
        a.informativeText = urls.prefix(5).map{$0.lastPathComponent}.joined(separator:"\n")
        a.addButton(withTitle:"移到废纸篓")
        a.addButton(withTitle:"取消")
        if a.runModal() == .alertFirstButtonReturn { batch(urls){ try fm.trashItem(at:$0,resultingItemURL:nil) } }
    }
    @objc func copyFiles(){
        guard !selected.isEmpty else {return}
        let p = NSPasteboard.general
        p.clearContents()
        p.writeObjects(selected.map{$0.url as NSURL})
        cutCount = nil
        status.stringValue = "已复制 \(selected.count) 个项目"
    }
    @objc func cut(){ guard !selected.isEmpty else {return};copyFiles();cutCount = NSPasteboard.general.changeCount;status.stringValue = "已剪切 \(selected.count) 个项目"}
    @objc func paste(){
        guard !busy else {return}
        let p = NSPasteboard.general
        guard let urls = p.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!urls.isEmpty else {warn("剪贴板中没有文件");return}
        let move = cutCount == p.changeCount, dest = current
        cutCount = nil
        batch(urls){try transfer($0,to:dest,move:move)}
    }
    func item(_ name:String,_ action:Selector,_ key:String = "",_ modifiers:NSEvent.ModifierFlags = .command)->NSMenuItem {
        let i = NSMenuItem(title:name,action:action,keyEquivalent:key)
        i.target = self
        i.keyEquivalentModifierMask = modifiers
        return i
    }
    func context()->NSMenu {
        let m = NSMenu()
        m.items = [item("打开",#selector(openSelected),"o"),item("在新标签页打开",#selector(openTab)),item("在访达中显示",#selector(reveal)),.separator(),
                   item("新建文件夹",#selector(newFolder),"n",[.shift,.command]),item("重命名",#selector(rename),"r",[.shift,.command]),
                   .separator(),item("剪切",#selector(cut),"x"),item("复制",#selector(copyFiles),"c"),item("粘贴",#selector(paste),"v"),
                   .separator(),item("透明压缩…",#selector(compressFiles)),item("还原透明压缩…",#selector(restoreFiles)),
                   .separator(),item("移到废纸篓",#selector(trash),"\u{8}"),item("刷新",#selector(refresh),"r")]
        m.addItem(.separator())
        m.addItem(item("在此处打开终端",#selector(terminalHere)))
        m.addItem(item("在系统终端打开",#selector(systemTerminal)))
        if repo != nil {
            m.addItem(.separator())
            m.addItem(item("添加到 .gitignore…",#selector(ignoreSelection)))
            m.addItem(item("Git 差异",#selector(diff)))
            m.addItem(item("Git 暂存",#selector(stage)))
            m.addItem(item("Git 取消暂存",#selector(unstage)))
        }
        return m
    }
    func validateMenuItem(_ menuItem:NSMenuItem)->Bool {
        switch menuItem.action {
        case #selector(compressFiles):return canChangeCompression(restore:false)
        case #selector(restoreFiles):return canChangeCompression(restore:true)
        case #selector(ignoreSelection):return !busy && repo != nil && !selected.isEmpty
        case #selector(diff),#selector(pull),#selector(push),#selector(branches):return !busy && repo != nil
        case #selector(changeAppearance(_:)):menuItem.state = menuItem.tag == UserDefaults.standard.integer(forKey:"appearanceMode") ? .on:.off;return true
        case #selector(toggleFolderSizes): menuItem.state = showFolderSizes ? .on:.off;return true
        case #selector(rename): return !busy && selected.count == 1
        case #selector(cut),#selector(copyFiles),#selector(trash),#selector(openSelected): return !busy && !selected.isEmpty
        case #selector(newFolder),#selector(paste): return !busy
        default:return true
        }
    }
    @objc func find(){search.selectText(nil)}
    func menus(){
        let main = NSMenu()
        func add(_ title:String,_ menu:NSMenu){
            menu.title = title
            main.addItem(withTitle:title,action:nil,keyEquivalent:"").submenu = menu
        }
        let app = NSMenu()
        app.addItem(item("完全磁盘访问权限…",#selector(diskAccess)))
        app.addItem(.separator())
        app.addItem(withTitle:"退出 ZExp",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        add("ZExp",app)
        let edit = NSMenu()
        for (name,cmd,key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(cmd),keyEquivalent:key)
        }
        add("编辑",edit)
        add("文件",context())
        let nav = NSMenu()
        nav.items = [item("新建标签页",#selector(newTab),"t"),item("关闭标签页",#selector(closeTab),"w"),item("切换预览",#selector(togglePreview),"p"),item("后退",#selector(goBack),"["),item("前进",#selector(goForward),"]"),item("上一级",#selector(up),"\u{f700}"),item("输入路径",#selector(editPath),"l"),item("搜索",#selector(find),"f"),item("隐藏项目",#selector(toggleHidden),".",[.command,.shift])]
        nav.addItem(.separator())
        nav.addItem(item("显示上一个标签页",#selector(previousTab),"[",[.command,.shift]))
        nav.addItem(item("显示下一个标签页",#selector(nextTab),"]",[.command,.shift]))
        add("前往",nav)
        let viewMenu = NSMenu()
        viewMenu.items = [item("显示文件夹大小",#selector(toggleFolderSizes)),item("切换预览",#selector(togglePreview)),item("显示隐藏项目",#selector(toggleHidden))]
        let appearance = NSMenu()
        for (i,title) in ["跟随系统","浅色","深色"].enumerated() {
            let entry = item(title,#selector(changeAppearance(_:)))
            entry.tag = i
            appearance.addItem(entry)
        }
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle:"外观",action:nil,keyEquivalent:"").submenu = appearance
        add("显示",viewMenu)
        let gitMenu = NSMenu()
        gitMenu.items = [item("查看变更",#selector(diff),"g",[.command,.shift]),item("分支",#selector(branches)),item("拉取",#selector(pull)),item("推送",#selector(push))]
        gitMenu.addItem(.separator())
        gitMenu.addItem(item("添加到 .gitignore…",#selector(ignoreSelection)))
        add("Git",gitMenu)
        let term = NSMenu()
        term.items = [item("显示或隐藏终端",#selector(toggleTerminal)) ,item("在此处打开终端",#selector(terminalHere)),item("在系统终端打开",#selector(systemTerminal))]
        term.items[0].keyEquivalent = "`"
        term.items[0].keyEquivalentModifierMask = .control
        add("终端",term)
        NSApp.mainMenu = main
    }
    var pins:[String] { UserDefaults.standard.stringArray(forKey:"pins") ?? [] }
    func pin(){
        var list = pins
        if list.contains(current.path){list.removeAll{$0 == current.path}} else {list.append(current.path)}
        UserDefaults.standard.set(list,forKey:"pins")
        folderTree.reload(restore:true);update()
    }
    func drawTabs(){
        tabStrip.isHidden = tabs.count < 2
        newTabButton.isHidden = !tabStrip.isHidden
        tabStrip.reload(self)
    }
    func switchTab(_ index:Int,save:Bool = true){
        if save {tabs[active] = Tab(url:current,back:back,forward:forward,query:search.stringValue)}
        active = index
        let t = tabs[index]
        current = t.url; back = t.back; forward = t.forward; search.stringValue = t.query
        resetSizes()
        files = []; repo = nil; gitID += 1; gitSurface.isHidden = true; path.url = current
        display();drawTabs();go(current)
    }
    @objc func newTab(){tabs.append(Tab(url:current));switchTab(tabs.count-1)}
    @objc func openTab(){tabs.append(Tab(url:selected.first.flatMap{$0.folder ? $0.url:nil} ?? current));switchTab(tabs.count-1)}
    @objc func closeTab(){if tabs.count > 1 {removeTab(active)} else {window.performClose(nil)}}
    func removeTab(_ i:Int){
        guard tabs.count > 1 else {return}
        tabs.remove(at:i)
        if i == active {switchTab(min(active,tabs.count-1),save:false)}
        else {if i < active {active -= 1};drawTabs()}
    }
    @objc func togglePreview(){previewSurface.isHidden.toggle(); showPreview();update()}
    func showPreview(){
        previewHint.isHidden = grid.numberOfSelectedRows != 0
        preview.isHidden = grid.numberOfSelectedRows != 1
        guard !previewSurface.isHidden,grid.numberOfSelectedRows == 1,let e = selected.first else {
            preview.previewItem = nil
            detail.stringValue = grid.numberOfSelectedRows > 1 ? "已选择多个项目":""
            return
        }
        detail.stringValue = e.name
        preview.previewItem = e.url as NSURL
    }
    func applicationDidBecomeActive(_ notification:Notification){if path.url != nil && !busy {loadGit()}}
    func loadGit(){
        gitID += 1
        let id = gitID, dir = current, list = files.map{$0.url}
        DispatchQueue.global(qos:.utility).async {
            let r = try? Repo(dir)
            let map = r?.summary(list) ?? [:]
            DispatchQueue.main.async {
                guard self.gitID == id else {return}
                self.repo = r; self.codes = map
                self.gitSurface.isHidden = r == nil
                let column = self.grid.tableColumns.first{$0.identifier.rawValue == "4"}!
                column.isHidden = r == nil
                if let r {
                    if self.grid.column(withIdentifier:column.identifier) == 4 {self.grid.moveColumn(4,toColumn:1)}
                    self.branch.stringValue = "\(r.branch)  \(r.upstreamStatus)  ·  \(r.changes.count) 项变更  ·  已暂存 \(r.staged)"
                    self.branch.toolTip = r.root.path
                }
                self.display(keep:true)
                self.showPreview()
            }
        }
    }
    func gitTask(_ title:String? = nil,progress:String = "正在执行 Git 操作…",reload:Bool = false,_ block:@escaping (Repo,[URL])throws->String){
        guard !busy,let r = repo else {return}
        let urls = selected.map{$0.url}
        progressText = progress
        busy = true;update()
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try block(r,urls) }
            DispatchQueue.main.async {
                self.busy = false;self.progressText = ""
                self.update()
                if reload && self.repo?.root == r.root {
                    if fm.fileExists(atPath:self.current.path) {self.refresh()} else {self.go(r.root)}
                } else {self.loadGit()}
                switch result {
                case .failure(let e): self.warn(e.localizedDescription)
                case .success(let output): if let title {self.report(title,output)}
                }
            }
        }
    }
    func report(_ title:String,_ output:String){
        let a = NSAlert()
        a.messageText = title
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x:0,y:0,width:680,height:390)
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        text.string = String(output.prefix(500000))
        a.accessoryView = scroll
        a.addButton(withTitle:"关闭")
        a.runModal()
    }
    @objc func diff(){
        guard !busy,let r = repo else {return}
        changesPanel = ChangesPanel(self,r,selected.first?.url)
        changesPanel?.present()
        changesPanel = nil
    }
    @objc func stage(){gitTask{try $0.stage($1,undo:false)}}
    @objc func unstage(){gitTask{try $0.stage($1,undo:true)}}
    @objc func commit(){
        guard !busy,let r = repo else {return}
        let panel = ChangesPanel(self,r,nil,review:true)
        panel.present()
    }
    func windowShouldClose(_ sender:NSWindow)->Bool { !busy && console.canClose() }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply { !busy && console.canClose() ? .terminateNow:.terminateCancel }
}

let app = NSApplication.shared
let explorer = MainActor.assumeIsolated { Explorer() }
app.delegate = explorer
app.setActivationPolicy(.regular)
app.run()

extension Explorer {
    @objc func diskAccess(){
        let a = NSAlert()
        a.messageText = "允许 ZExp 完全访问磁盘"
        a.informativeText = """
        如需管理受隐私保护的目录，可在「隐私与安全性」→「完全磁盘访问权限」里开启 ZExp。普通文件管理可跳过此步骤。

        如果列表中没有 ZExp，请点「+」，按 ⇧⌘G 后输入下方路径，选择本应用。按系统提示退出并重新打开应用。

        此权限可能让内嵌终端和 Git 脚本访问敏感文件。请只运行你信任的命令和仓库。
        """
        let location = NSTextField(wrappingLabelWithString:Bundle.main.bundlePath)
        location.isSelectable = true
        location.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        location.preferredMaxLayoutWidth = 400
        location.frame.size = NSSize(width:400,height:max(40,location.fittingSize.height))
        a.accessoryView = location
        a.addButton(withTitle:"打开系统设置")
        a.addButton(withTitle:"稍后")
        a.addButton(withTitle:"在访达中显示应用")
        switch a.runModal(){
        case .alertFirstButtonReturn:
            if !ws.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!){
                ws.open(URL(fileURLWithPath:"/System/Applications/System Settings.app"))
            }
        case .alertThirdButtonReturn: ws.activateFileViewerSelecting([Bundle.main.bundleURL])
        default:break
        }
    }
    func directoryError(_ error:Error){
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoPermissionError {
            let a = NSAlert()
            a.messageText = "没有读取此文件夹的权限"
            a.informativeText = "请检查文件夹的访问权限。对于受系统隐私保护的位置，可以查看完全磁盘访问权限的设置方法。"
            a.addButton(withTitle:"关闭")
            a.addButton(withTitle:"查看设置方法")
            if a.runModal() == .alertSecondButtonReturn {diskAccess()}
        } else {warn(error.localizedDescription)}
    }
}

extension Explorer {
    @objc func toggleFolderSizes(){
        showFolderSizes.toggle()
        UserDefaults.standard.set(showFolderSizes,forKey:"showFolderSizes")
        resetSizes()
        display(keep:true)
    }
    func resetSizes(){
        sizeEpoch += 1
        sizeQueue.cancelAllOperations()
        sizeJobs.removeAll()
        sizes.removeAll()
    }
    func startSize(_ entry:Entry,priority:Bool){
        let dir = entry.url
        guard sizes[dir] == nil else {return}
        if let job = sizeJobs[dir] {
            if priority {job.queuePriority = .high}
            return
        }
        let epoch = sizeEpoch
        let job = BlockOperation()
        job.queuePriority = priority ? .high:.low
        job.addExecutionBlock { [weak self,weak job] in
            guard let job,!job.isCancelled else {return}
            let target = entry.package ? dir.resolvingSymlinksInPath():dir
            guard let result = FolderSize.calculate(target,cancelled:{job.isCancelled}) else {return}
            DispatchQueue.main.async { [weak self] in
                guard let self,epoch == self.sizeEpoch else {return}
                self.sizeJobs[dir] = nil
                self.sizes[dir] = result
                if self.sizeJobs.isEmpty && self.grid.sortDescriptors.first?.key == "3" {
                    self.display(keep:true)
                } else if let i = self.visible.firstIndex(where:{$0.url == dir}) {
                    let col = self.grid.column(withIdentifier:.init("3"))
                    self.grid.reloadData(forRowIndexes:[i],columnIndexes:[col])
                }
            }
        }
        sizeJobs[dir] = job
        sizeQueue.addOperation(job)
    }
    func sizeText(_ e:Entry)->String {
        if e.folder || e.package {
            guard e.package || showFolderSizes else {return ""}
            startSize(e,priority:true)
            guard let v = sizes[e.url] else {return "计算中…"}
            if v.partial && v.bytes == 0 {return "不完整"}
            if v.bytes == 0 {return "0 字节"}
            return (v.partial ? "≥ ":"")+ByteCountFormatter.string(fromByteCount:v.bytes,countStyle:.file)
        }
        if e.bytes < 0 {return "—"}
        if e.bytes == 0 {return "0 字节"}
        return ByteCountFormatter.string(fromByteCount:Int64(e.bytes),countStyle:.file)
    }
}
