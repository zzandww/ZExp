import AppKit

final class ChangeOutline:NSOutlineView {
    weak var panel:ChangesPanel?
    @objc func ignoreItems(){panel?.ignoreItems()}
    override func menu(for event:NSEvent)->NSMenu? {
        let index = row(at:convert(event.locationInWindow,from:nil))
        guard index >= 0,let n = item(atRow:index) as? ChangeNode,!n.group,let panel,!panel.writing else {return nil}
        if !selectedRowIndexes.contains(index) {selectRowIndexes([index],byExtendingSelection:false)}
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle:"添加到 .gitignore…",action:#selector(ignoreItems),keyEquivalent:"").target = self
        return menu
    }
}

@MainActor final class ChangesPanel:NSObject, NSWindowDelegate,NSOutlineViewDataSource,NSOutlineViewDelegate,NSSearchFieldDelegate {
    unowned let owner:Explorer
    var repo:Repo
    let review:Bool
    var hasConflicts = false
    var snapshot = "", committed:String?, submitting = false
    let subject = NSTextField(), details = NSTextView()
    let notice = label("",12), counter = label("",11)
    let send = NSButton(title:"提交",target:nil,action:nil)
    var initial:URL?
    var roots = [ChangeNode]()
    var tree = !UserDefaults.standard.bool(forKey:"flatChanges")
    var collapsed = Set<String>()
    var rebuilding = false
    let mode = NSSegmentedControl(labels:["树形","列表"],trackingMode:.selectOne,target:nil,action:nil)
    var items = [Change]()
    var serial = 0
    var writing = false, wantsCommit = false
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1030,height:646),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
    lazy var ignoreButton = Button("eye.slash","忽略","将所选文件或文件夹加入仓库的 .gitignore"){[weak self] in self?.ignoreItems()}
    let table = ChangeOutline(), filter = NSSearchField()
    let file = label("选择文件查看差异"), stats = label("",12), summary = label("",12)
    let scroll = NSTextView.scrollableTextView()
    var text:NSTextView {scroll.documentView as! NSTextView}
    lazy var stage = Button("plus.circle","暂存","暂存所选工作区文件"){[weak self] in self?.apply(false)}
    lazy var undo = Button("minus.circle","取消暂存","取消所选暂存区文件的暂存"){[weak self] in self?.apply(true)}
    lazy var commit = Button("checkmark.circle.fill","提交","提交暂存区"){[weak self] in
        guard let self else {return}
        self.wantsCommit = true
        self.window.close()
    }
    init(_ owner:Explorer,_ repo:Repo,_ initial:URL?,review:Bool = false){
        self.review = review
        self.owner = owner;self.repo = repo;self.initial = initial
    }
    func present(){
        Theme.backdrop(window)
        window.isReleasedWhenClosed = false
        window.title = (review ? "确认提交":"Git 变更")+"   ·   "+repo.root.lastPathComponent
        if review {window.setContentSize(NSSize(width:1030,height:726))}
        window.delegate = self
        window.minSize = NSSize(width:820,height:review ? 540:400)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 9
        fill(stack,window.contentView!,12,10)
        func add(_ v:NSView,_ inset:CGFloat = 0,_ height:CGFloat = 0){
            stack.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo:stack.widthAnchor,constant:-inset*2).isActive = true
            if height > 0 {v.heightAnchor.constraint(equalToConstant:height).isActive = true}
        }
        filter.placeholderString = "按路径筛选变更"
        filter.delegate = self
        filter.widthAnchor.constraint(equalToConstant:238).isActive = true
        summary.textColor = .labelColor
        summary.font = .systemFont(ofSize:13,weight:.medium)
        let refresh = Button("arrow.clockwise","","刷新变更"){[weak self] in self?.reload()}
        mode.target = self
        mode.action = #selector(toggleView)
        mode.selectedSegment = tree ? 0:1
        mode.setWidth(49,forSegment:0);mode.setWidth(49,forSegment:1)
        let bar = row([NSImageView(image:NSImage(systemSymbolName:"arrow.triangle.branch",accessibilityDescription:nil)!),summary,NSView(),mode,ignoreButton,filter,refresh])
        ignoreButton.isHidden = review
        filter.isHidden = review
        add(Theme.surround(bar,color:Theme.glassBase,amount:0.32,inset:14,glass:true),0,44)
        let sidebar = NSScrollView()
        sidebar.widthAnchor.constraint(equalToConstant:314).isActive = true
        sidebar.hasVerticalScroller = true
        sidebar.autohidesScrollers = true
        table.panel = review ? nil:self
        table.headerView = nil
        table.style = .fullWidth
        table.backgroundColor = .clear
        sidebar.drawsBackground = false
        table.allowsMultipleSelection = true
        let col = NSTableColumn(identifier:.init("change"))
        col.width = 220
        col.minWidth = 120
        col.resizingMask = .autoresizingMask
        table.autoresizesOutlineColumn = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(col)
        table.outlineTableColumn = col
        table.indentationPerLevel = 13
        table.target = self
        table.doubleAction = #selector(toggleFolder)
        table.delegate = self;table.dataSource = self
        sidebar.documentView = table
        let right = NSStackView()
        right.orientation = .vertical;right.spacing = 0
        let head = row([file,NSView(),stats])
        file.font = .systemFont(ofSize:13,weight:.medium)
        stats.font = .monospacedSystemFont(ofSize:12,weight:.medium)
        stats.setContentCompressionResistancePriority(.required,for:.horizontal)
        right.addArrangedSubview(head)
        head.heightAnchor.constraint(equalToConstant:40).isActive = true
        head.widthAnchor.constraint(equalTo:right.widthAnchor,constant:-28).isActive = true
        text.isEditable = false;text.isSelectable = true
        text.backgroundColor = .textBackgroundColor
        text.textColor = .textColor
        text.isAutomaticLinkDetectionEnabled = false
        text.textContainerInset = NSSize(width:8,height:12)
        text.isHorizontallyResizable = true
        text.textContainer?.widthTracksTextView = false
        text.textContainer?.containerSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        right.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo:right.widthAnchor).isActive = true
        let leftPanel = Theme.sidebar(sidebar)
        let rightPanel = Theme.surround(right,color:Theme.panel,amount:0.74)
        let body = row([leftPanel,rightPanel],gap:10)
        for view in [leftPanel,rightPanel] {view.heightAnchor.constraint(equalTo:body.heightAnchor).isActive = true}
        add(body)
        if review {compose(in:stack)}
        else {
            commit.contentTintColor = .controlAccentColor
            add(row([stage,undo,NSView(),commit,Button("xmark","关闭",""){[weak self] in self?.window.performClose(nil)}]),6,34)
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        reload()
        NSApp.runModal(for:window)
        if let committed {
            let alert = NSAlert()
            alert.messageText = "已提交到 "+repo.branch
            alert.informativeText = String(committed.prefix(500))
            alert.runModal()
        }
        if wantsCommit {
            owner.repo = repo
            owner.commit()
        }
        owner.loadGit()
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {!writing}
    func windowWillClose(_ notification:Notification){serial += 1;NSApp.stopModal()}
    func outlineView(_ outlineView:NSOutlineView,numberOfChildrenOfItem item:Any?)->Int {
        (item as? ChangeNode)?.children.count ?? roots.count
    }
    func outlineView(_ outlineView:NSOutlineView,child index:Int,ofItem item:Any?)->Any {
        ((item as? ChangeNode)?.children ?? roots)[index]
    }
    func outlineView(_ outlineView:NSOutlineView,isItemExpandable item:Any)->Bool {
        (item as? ChangeNode)?.change == nil
    }
    func outlineView(_ outlineView:NSOutlineView,shouldSelectItem item:Any)->Bool {
        (item as? ChangeNode)?.group == false
    }
    func outlineView(_ outlineView:NSOutlineView,isGroupItem item:Any)->Bool {
        (item as? ChangeNode)?.group == true
    }
    func outlineView(_ outlineView:NSOutlineView,heightOfRowByItem item:Any)->CGFloat {
        (item as? ChangeNode)?.group == true ? 32:(tree ? 29:47)
    }
    func outlineView(_ outlineView:NSOutlineView,viewFor column:NSTableColumn?,item:Any)->NSView? {
        guard let n = item as? ChangeNode else {return nil}
        if n.group {
            let heading = label((n.staged ? "暂存区":"工作区")+"  ·  \(n.count)",12)
            heading.font = .systemFont(ofSize:12,weight:.semibold)
            heading.textColor = .secondaryLabelColor
            return row([heading,NSView()])
        }
        guard let c = n.change else {
            let icon = NSImageView(image:NSImage(systemSymbolName:"folder.fill",accessibilityDescription:"文件夹")!)
            icon.contentTintColor = .controlAccentColor
            let count = label(String(n.count),11)
            count.textColor = .secondaryLabelColor
            let r = row([icon,label(n.name),NSView(),count],gap:6)
            r.toolTip = n.relative
            return r
        }
        let names = NSStackView(views:[label(c.url.lastPathComponent)])
        names.orientation = .vertical;names.alignment = .leading;names.spacing = 3
        if !tree {
            let path = (n.relative as NSString).deletingLastPathComponent
            let directory = label(path.isEmpty ? "仓库根目录":path,11)
            directory.textColor = .secondaryLabelColor
            names.addArrangedSubview(directory)
        }
        let color = ["A":Theme.green,"D":Theme.red,"?":Theme.blue,"U":Theme.red][String(c.code)] ?? Theme.amber
        let badge = ChangeBadge(c.title,color:color)
        let icon = NSImageView(image:ws.icon(forFile:c.path))
        icon.widthAnchor.constraint(equalToConstant:18).isActive = true
        icon.heightAnchor.constraint(equalToConstant:18).isActive = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        let view = row([icon,names,NSView(),badge],gap:6)
        view.toolTip = n.relative
        return view
    }
    func outlineViewItemDidCollapse(_ notification:Notification){
        if !rebuilding,let n = notification.userInfo?["NSObject"] as? ChangeNode {collapsed.insert(n.key)}
    }
    func outlineViewItemDidExpand(_ notification:Notification){
        if !rebuilding,let n = notification.userInfo?["NSObject"] as? ChangeNode {collapsed.remove(n.key)}
    }
    @objc func toggleView(){
        tree = mode.selectedSegment == 0
        UserDefaults.standard.set(!tree,forKey:"flatChanges")
        list()
    }
    @objc func toggleFolder(){
        guard table.clickedRow >= 0,let n = table.item(atRow:table.clickedRow) as? ChangeNode,n.change == nil else {return}
        if table.isItemExpanded(n){table.collapseItem(n)} else {table.expandItem(n)}
    }
    var selectedNodes:[ChangeNode] {table.selectedRowIndexes.compactMap{table.item(atRow:$0) as? ChangeNode}}
    var selected:[Change] {
        var seen = Set<String>()
        return selectedNodes.flatMap{$0.files()}.filter{seen.insert(($0.staged ? "s":"w")+$0.path).inserted}
    }
    func controlTextDidChange(_ obj:Notification){
        if review {updateReview()} else {list()}
    }
    func list(){
        let old = Set(selectedNodes.map{$0.key})
        let desired = selected.first?.path ?? initial.map{physicalPath($0.deletingLastPathComponent())+"/"+$0.lastPathComponent}
        initial = nil
        rebuilding = true
        table.deselectAll(nil)
        summary.stringValue = "\(repo.branch)   ·   \(repo.changes.count) 个文件   ·   \(items.filter{$0.staged}.count) 已暂存"
        if review {
            hasConflicts = repo.changes.values.contains{["DD","AU","UD","UA","DU","AA","UU"].contains($0)}
            summary.stringValue = "\(repo.branch)   ·   \(items.count) 个待提交文件"
            updateReview()
        }
        summary.toolTip = summary.stringValue
        roots = ChangeNode.make(items,root:repo.root,tree:tree,query:filter.stringValue)
        table.reloadData()
        func expand(_ n:ChangeNode){
            guard n.change == nil, !collapsed.contains(n.key) || !filter.stringValue.isEmpty else {return}
            table.expandItem(n)
            for child in n.children where child.change == nil {expand(child)}
        }
        roots.forEach(expand)
        table.sizeLastColumnToFit()
        var indices = IndexSet(), first:Int?, matching:Int?
        for i in 0..<table.numberOfRows {
            guard let n = table.item(atRow:i) as? ChangeNode else {continue}
            if old.contains(n.key) {indices.insert(i)}
            if let change = n.change {
                if first == nil {first = i}
                if let desired,matching == nil,change.path == desired || change.path.hasPrefix(desired+"/") {matching = i}
            }
        }
        if indices.isEmpty,let i = matching ?? first {indices.insert(i)}
        table.selectRowIndexes(indices,byExtendingSelection:false)
        if let i = indices.first {table.scrollRowToVisible(i)}
        rebuilding = false
        show()
    }
    func ignoreItems(){
        guard !writing,!review,!selectedNodes.isEmpty else {return}
        let urls = Set(selectedNodes.map{repo.root.appendingPathComponent($0.relative)})
        writing = true
        show()
        owner.addIgnore(repo,Array(urls).sorted{$0.path < $1.path}) { [weak self] in
            self?.writing = false
            self?.reload()
        }
    }
    func reload(_ changes:[Change] = [],unstage:Bool = false){
        guard !writing else {return}
        let r = repo, checking = review
        writing = true
        updateReview()
        serial += 1
        ignoreButton.isEnabled = false
        stage.isEnabled = false;undo.isEnabled = false;commit.isEnabled = false
        summary.stringValue = "正在更新变更列表…"
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { () -> (Repo,String) in
                if !changes.isEmpty {
                    try r.checkCurrentBranch()
                    _ = try r.stage(changes.map{$0.url},undo:unstage)
                }
                let before = checking ? try r.stagedSnapshot():""
                let current = try Repo(r.root,allUntracked:!checking)
                if checking,try current.stagedSnapshot() != before {throw GitFailure("暂存区有变化，请刷新后重新核对。")}
                return (current,before)
            }
            DispatchQueue.main.async {
                self.writing = false
                do {
                    (self.repo,self.snapshot) = try result.get()
                    self.items = self.repo.changeList.filter{!self.review || $0.staged}
                } catch {
                    self.snapshot = ""
                    self.items = []
                    self.owner.warn(error.localizedDescription)
                }
                self.list()
            }
        }
    }
    func apply(_ unstage:Bool){
        let changes = selected.filter{$0.staged == unstage}
        if !changes.isEmpty {reload(changes,unstage:unstage)}
    }
    func outlineViewSelectionDidChange(_ notification:Notification){if !rebuilding {show()}}
    func show(){
        serial += 1
        let selected = self.selected
        ignoreButton.isEnabled = !writing && !selectedNodes.isEmpty
        stage.isEnabled = !writing && selected.contains{!$0.staged}
        undo.isEnabled = !writing && selected.contains{$0.staged}
        commit.isEnabled = !writing && items.contains{$0.staged} && !items.contains{$0.code == "U"}
        stats.stringValue = ""
        guard let c = selected.first else {
            file.stringValue = items.isEmpty ? "工作区干净":"选择变更"
            text.string = roots.isEmpty ? (items.isEmpty ? "没有待提交的变更。":"没有匹配的文件。"):""
            return
        }
        if selectedNodes.contains(where:{$0.change == nil}) {
            file.stringValue = selectedNodes.count == 1 ? selectedNodes[0].relative : "所选变更"
            stats.stringValue = "\(selected.count) 个变更"
            text.string = selected.map{($0.staged ? "暂存区":"工作区")+"    "+$0.title+"    "+String($0.path.dropFirst(repo.root.path.count+1))}.joined(separator:"\n")
            return
        }
        let id = serial,r = repo
        file.stringValue = (c.staged ? "暂存区  /  ":"工作区  /  ")+String(c.path.dropFirst(r.root.path.count+1))
        file.toolTip = c.path
        text.string = "正在加载…"
        DispatchQueue.global(qos:.userInitiated).async {
            let value:String
            do {value = try r.patch(c)} catch {value = error.localizedDescription}
            let result = renderPatch(value)
            DispatchQueue.main.async {
                guard id == self.serial else {return}
                self.text.textStorage?.setAttributedString(result.0)
                self.text.scrollToBeginningOfDocument(nil)
                self.stats.stringValue = selected.count > 1 ? "已选 \(selected.count) 项":result.1
            }
        }
    }
}

func renderPatch(_ patch:String)->(NSAttributedString,String) {
    let result = NSMutableAttributedString()
    let font = NSFont.monospacedSystemFont(ofSize:12,weight:.regular)
    var old = 0,new = 0,plus = 0,minus = 0,inside = false
    func append(_ str:String,_ ink:NSColor,_ bg:NSColor = .clear){
        result.append(NSAttributedString(string:str,attributes:[.font:font,.foregroundColor:ink,.backgroundColor:bg]))
    }
    let capped = patch.prefix(500001)
    for (idx,l) in capped.split(separator:"\n",omittingEmptySubsequences:false).enumerated() {
        if idx >= 6000 {append("仅显示前 6000 行。",.secondaryLabelColor);break}
        if l.hasPrefix("@@ ") {
            let fields = l.split(separator:" ")
            func start(_ range:Substring)->Int {Int(range.dropFirst().prefix{$0.isNumber}) ?? 0}
            if fields.count >= 3 {old = start(fields[1]);new = start(fields[2]);inside = true}
            append("  "+l+"  \n",.controlAccentColor,.controlAccentColor.withAlphaComponent(0.10))
        } else if inside && (l.first == "+" || l.first == "-" || l.first == " ") {
            let add = l.first == "+", del = l.first == "-"
            let tint:NSColor = add ? Theme.green:del ? Theme.red:.textColor
            let bg:NSColor = add || del ? tint.withAlphaComponent(0.12):.clear
            func number(_ n:Int)->String {String(format:"%5d",n)}
            append((add ? "     ":number(old))+" "+(del ? "     ":number(new))+"  ",.secondaryLabelColor,bg)
            append(String(l)+"\n",tint,bg)
            if !add {old += 1}; if !del {new += 1}
            if add {plus += 1}; if del {minus += 1}
        } else if !l.isEmpty && !l.hasPrefix("diff --git") && !l.hasPrefix("index ") {
            append(String(l)+"\n",.secondaryLabelColor)
        }
    }
    if capped.count > 500000 {append("预览已截断。",.secondaryLabelColor)}
    if result.length == 0 {append("暂无文本差异。",.secondaryLabelColor)}
    return (result,"+\(plus)   −\(minus)")
}
