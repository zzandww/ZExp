import AppKit

@MainActor final class FolderNode:NSObject {
    let url:URL?
    let title:String
    let icon:String
    var children = [FolderNode]()
    var loaded = false
    var loading = false
    var group:Bool {url == nil && loaded}
    init(_ url:URL?,_ title:String,_ icon:String = "folder") {
        self.url = url
        self.title = title
        self.icon = icon
    }
}

final class SidebarOutline:NSOutlineView {
    weak var source:FolderTree?
    override func menu(for event:NSEvent)->NSMenu? {
        let i = row(at:convert(event.locationInWindow,from:nil))
        guard i >= 0,let node = item(atRow:i) as? FolderNode,let url = node.url,let source else {return nil}
        let menu = NSMenu()
        func add(_ label:String,_ selector:Selector){
            let item = menu.addItem(withTitle:label,action:selector,keyEquivalent:"")
            item.target = source;item.representedObject = url
        }
        add("在新标签页打开",#selector(source.openTab(_:)))
        add("在此处打开终端",#selector(source.terminal(_:)))
        return menu
    }
    override func keyDown(with event:NSEvent){
        if event.keyCode == 36,selectedRow >= 0,let n = item(atRow:selectedRow) as? FolderNode,let url = n.url {
            source?.owner?.go(url)
        } else {super.keyDown(with:event)}
    }
}

@MainActor final class FolderTree:NSObject,NSOutlineViewDataSource,NSOutlineViewDelegate {
    weak var owner:Explorer?
    let table = SidebarOutline()
    let mode = NSSegmentedControl(labels:["目录树","列表"],trackingMode:.selectOne,target:nil,action:nil)
    var tree = !UserDefaults.standard.bool(forKey:"flatSidebar")
    var roots = [FolderNode]()
    var wanted:URL?
    var hidden = false
    var epoch = 0
    var pending = Set<String>()
    func build(_ explorer:Explorer)->NSView {
        owner = explorer
        mode.target = self; mode.action = #selector(changeView)
        mode.selectedSegment = tree ? 0:1
        mode.controlSize = .small
        mode.setWidth(77,forSegment:0);mode.setWidth(77,forSegment:1)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.style = .sourceList
        table.headerView = nil
        table.indentationPerLevel = 12
        table.backgroundColor = .clear
        table.rowHeight = 27
        let col = NSTableColumn(identifier:.init("folders"))
        col.width = 125;col.minWidth = 60
        table.autoresizesOutlineColumn = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(col)
        table.outlineTableColumn = col
        table.source = self
        table.dataSource = self;table.delegate = self
        table.target = self;table.action = #selector(clicked)
        table.registerForDraggedTypes([.fileURL])
        scroll.documentView = table
        let panel = NSStackView()
        panel.orientation = .vertical
        panel.spacing = 2
        panel.addArrangedSubview(mode)
        panel.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalToConstant:198).isActive = true
        panel.widthAnchor.constraint(equalToConstant:198).isActive = true
        panel.edgeInsets = NSEdgeInsets(top:8,left:0,bottom:0,right:0)
        reload()
        return panel
    }
    @objc func changeView(){
        tree = mode.selectedSegment == 0
        UserDefaults.standard.set(!tree,forKey:"flatSidebar")
        reload()
    }
    @objc func openTab(_ item:NSMenuItem){
        guard let owner,let url = item.representedObject as? URL else {return}
        owner.tabs.append(Explorer.Tab(url:url));owner.switchTab(owner.tabs.count-1)
    }
    @objc func terminal(_ item:NSMenuItem){
        if let url = item.representedObject as? URL {owner?.console.start(url)}
    }
    @objc func clicked(){
        guard let owner,table.clickedRow >= 0,let n = table.item(atRow:table.clickedRow) as? FolderNode,let u = n.url else {return}
        if NSEvent.modifierFlags.contains(.command) {
            owner.tabs.append(Explorer.Tab(url:u));owner.switchTab(owner.tabs.count-1)
        } else {owner.go(u)}
    }
    func reload(restore:Bool = false){
        guard let owner else {return}
        pending.removeAll()
        if restore && hidden == owner.hidden {
            for i in 0..<table.numberOfRows {
                if let n = table.item(atRow:i) as? FolderNode,table.isItemExpanded(n),let path = n.url?.path {pending.insert(path)}
            }
        }
        epoch += 1;hidden = owner.hidden
        let favorites = FolderNode(nil,"快速访问"), disks = FolderNode(nil,"位置")
        for path in owner.pins {
            let u = URL(fileURLWithPath:path,isDirectory:true)
            favorites.children.append(FolderNode(u,u.lastPathComponent,"star"))
        }
        favorites.children.append(FolderNode(home,"个人文件夹","house"))
        for (dir,name,icon) in [("Desktop","桌面","desktopcomputer"),("Downloads","下载","arrow.down.circle"),("Documents","文稿","doc"),("Pictures","图片","photo"),("Music","音乐","music.note"),("Movies","影片","film")] {
            favorites.children.append(FolderNode(home.appendingPathComponent(dir,isDirectory:true),name,icon))
        }
        let disk = URL(fileURLWithPath:"/",isDirectory:true)
        disks.children = [FolderNode(URL(fileURLWithPath:"/Applications",isDirectory:true),"应用程序","square.grid.2x2"),FolderNode(disk,(try? disk.resourceValues(forKeys:[.volumeLocalizedNameKey]).volumeLocalizedName) ?? "Macintosh HD","internaldrive")]
        for u in fm.mountedVolumeURLs(includingResourceValuesForKeys:nil,options:.skipHiddenVolumes) ?? [] where u.path.hasPrefix("/Volumes/") {
            disks.children.append(FolderNode(u,u.lastPathComponent,"externaldrive"))
        }
        roots = [favorites,disks]
        for group in roots {
            group.loaded = true
        }
        table.reloadData()
        roots.forEach{table.expandItem($0);restoreChildren($0)}
        reveal(owner.current)
    }
    func restoreChildren(_ node:FolderNode){
        guard tree,!pending.isEmpty else {return}
        for child in node.children {
            if let u = child.url,pending.remove(u.path) != nil {table.expandItem(child)}
        }
    }
    func reveal(_ u:URL){
        wanted = u
        func contains(_ n:FolderNode)->Bool {
            guard let path = n.url?.path else {return false}
            return u.path == path || path == "/" || u.path.hasPrefix(path+"/")
        }
        guard var n = roots.flatMap({$0.children}).filter(contains).max(by:{$0.url!.path.count < $1.url!.path.count}) else {return}
        if tree {
            while n.url?.path != u.path {
                if !table.isItemExpanded(n) {table.expandItem(n)}
                if !n.loaded {return}
                guard let next = n.children.first(where:contains) else {break}
                n = next
            }
        }
        wanted = nil
        let index = table.row(forItem:n)
        if index >= 0 && n.url?.path == u.path {
            table.selectRowIndexes([index],byExtendingSelection:false)
            table.scrollRowToVisible(index)
        } else {table.deselectAll(nil)}
    }
    func load(_ n:FolderNode){
        guard let u = n.url,!n.loading,!n.loaded else {return}
        n.loading = true
        let id = epoch,show = hidden
        n.children = [FolderNode(nil,"正在读取…")]
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { () -> [URL] in
                let properties:Set<URLResourceKey> = [.isDirectoryKey,.isPackageKey,.isSymbolicLinkKey]
                let children = try fm.contentsOfDirectory(at:u,includingPropertiesForKeys:Array(properties),options:show ? []:.skipsHiddenFiles)
                return children.compactMap { child -> URL? in
                    guard let v = try? child.resourceValues(forKeys:properties),v.isDirectory == true,v.isPackage != true,v.isSymbolicLink != true else {return nil}
                    return child
                }.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
            }
            DispatchQueue.main.async {
                guard self.epoch == id else {return}
                n.loading = false;n.loaded = true
                switch result {
                case .success(let nodes): n.children = nodes.map{FolderNode($0,$0.lastPathComponent)}
                case .failure: n.children = [FolderNode(nil,"无法读取此目录")]
                }
                self.table.reloadItem(n,reloadChildren:true)
                self.restoreChildren(n)
                if let target = self.wanted {self.reveal(target)}
            }
        }
    }
    func outlineView(_ view:NSOutlineView,numberOfChildrenOfItem item:Any?)->Int {
        guard let n = item as? FolderNode else {return roots.count}
        if tree && !n.loaded {load(n)}
        return n.children.count
    }
    func outlineView(_ view:NSOutlineView,child index:Int,ofItem item:Any?)->Any {
        ((item as? FolderNode)?.children ?? roots)[index]
    }
    func outlineView(_ view:NSOutlineView,isItemExpandable item:Any)->Bool {
        guard let n = item as? FolderNode else {return false}
        return n.group || (tree && n.url != nil && (!n.loaded || !n.children.isEmpty))
    }
    func outlineView(_ view:NSOutlineView,shouldSelectItem item:Any)->Bool {(item as? FolderNode)?.url != nil}
    func outlineView(_ view:NSOutlineView,isGroupItem item:Any)->Bool {(item as? FolderNode)?.group == true}
    func outlineView(_ view:NSOutlineView,viewFor column:NSTableColumn?,item:Any)->NSView? {
        guard let n = item as? FolderNode else {return nil}
        guard let u = n.url else {
            let title = label(n.title,11)
            title.font = .systemFont(ofSize:11,weight:.semibold)
            title.textColor = .secondaryLabelColor
            return row([title,NSView()])
        }
        let icon = NSImageView(image:NSImage(systemSymbolName:n.icon,accessibilityDescription:nil)!)
        icon.contentTintColor = .controlAccentColor
        icon.widthAnchor.constraint(equalToConstant:18).isActive = true
        let cell = row([icon,label(n.title),NSView()],gap:5)
        cell.toolTip = u.path
        return cell
    }
    func outlineView(_ view:NSOutlineView,validateDrop info:NSDraggingInfo,proposedItem item:Any?,proposedChildIndex index:Int)->NSDragOperation {
        guard let n = item as? FolderNode,let u = n.url else {return []}
        view.setDropItem(n,dropChildIndex:NSOutlineViewDropOnItemIndex)
        return owner?.dropOperation(info,u) ?? []
    }
    func outlineView(_ view:NSOutlineView,acceptDrop info:NSDraggingInfo,item:Any?,childIndex index:Int)->Bool {
        guard let u = (item as? FolderNode)?.url else {return false}
        return owner?.acceptFiles(info,u) ?? false
    }
}
