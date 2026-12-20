import AppKit

// Keep the new-tab button next to the last tab until the strip fills the window.
final class TabStrip:NSView {
    weak var owner:Explorer?
    private let scroller = NSScrollView()
    private let track = NSView()
    private var cells = [NSView]()
    private var widths = [NSLayoutConstraint]()
    private var current = 0
    private var revealCurrent = true
    private lazy var plus = Button("plus","","新建标签页 (⌘T)"){[weak self] in self?.owner?.newTab()}
    private lazy var list = Button("chevron.down","","所有标签页"){[weak self] in self?.menuTabs()}
    override init(frame:NSRect){
        super.init(frame:frame)
        scroller.drawsBackground = false
        scroller.documentView = track
        scroller.horizontalScrollElasticity = .none
        scroller.verticalScrollElasticity = .none
        addSubview(scroller)
        addSubview(plus)
        addSubview(list)
    }
    required init?(coder:NSCoder){fatalError()}
    func reload(_ explorer:Explorer){
        owner = explorer
        current = explorer.active
        cells.forEach{$0.removeFromSuperview()}
        cells.removeAll()
        widths.removeAll()
        for (i,tab) in explorer.tabs.enumerated() {
            let active = i == current
            let folder = FolderButton(explorer,tab.url,"folder.fill",tab.url.lastPathComponent){[weak explorer] in
                if let explorer,i != explorer.active { explorer.switchTab(i) }
            }
            folder.alignment = .left
            folder.cell?.lineBreakMode = .byTruncatingMiddle
            folder.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
            folder.font = .systemFont(ofSize:12.5,weight:active ? .medium:.regular)
            folder.contentTintColor = active ? .labelColor:.secondaryLabelColor
            folder.image = folder.image?.withSymbolConfiguration(.init(paletteColors:[active ? .controlAccentColor:.secondaryLabelColor]))
            folder.setAccessibilityLabel("标签页 "+tab.url.lastPathComponent)
            folder.setAccessibilityValue(active ? "当前标签页":"")
            let width = folder.widthAnchor.constraint(equalToConstant:150)
            width.isActive = true
            widths.append(width)
            let close = Button("xmark","","关闭标签页"){[weak explorer] in explorer?.removeTab(i)}
            close.image = close.image?.withSymbolConfiguration(.init(pointSize:10,weight:.medium))
            close.contentTintColor = .secondaryLabelColor
            close.widthAnchor.constraint(equalToConstant:30).isActive = true
            close.isHidden = explorer.tabs.count == 1
            let content = row([folder,close],gap:0)
            let cell:NSView
            if active {
                cell = Theme.surround(content,color:Theme.tab,amount:1,radius:9,inset:4,vertical:1)
                folder.image = folder.image?.withSymbolConfiguration(.init(paletteColors:[.controlAccentColor]))
            } else {
                cell = NSView()
                fill(content,cell,4,1)
                if i+1 < explorer.tabs.count && i+1 != current {
                    let divider = line(true)
                    cell.addSubview(divider)
                    divider.translatesAutoresizingMaskIntoConstraints = false
                    divider.trailingAnchor.constraint(equalTo:cell.trailingAnchor).isActive = true
                    divider.centerYAnchor.constraint(equalTo:cell.centerYAnchor).isActive = true
                }
            }
            track.addSubview(cell)
            cells.append(cell)
        }
        list.isHidden = cells.count < 2
        revealCurrent = true
        needsLayout = true
    }
    override func layout(){
        super.layout()
        guard !cells.isEmpty else {return}
        let available = max(110,bounds.width - 36 - (list.isHidden ? 0:34))
        let step = min(204,max(130,floor(available/CGFloat(cells.count))))
        let fullWidth = step*CGFloat(cells.count)
        let width = min(available,fullWidth)
        scroller.frame = NSRect(x:0,y:0,width:width,height:31)
        track.frame.size = NSSize(width:fullWidth,height:31)
        for (i,c) in cells.enumerated(){
            widths[i].constant = step-12-(cells.count == 1 ? 0:30)
            c.frame = NSRect(x:CGFloat(i)*step,y:0,width:step-4,height:31)
        }
        plus.frame = NSRect(x:width+2,y:1,width:30,height:29)
        list.frame = NSRect(x:bounds.width-32,y:1,width:30,height:29)
        if revealCurrent || width >= fullWidth {
            track.scrollToVisible(cells[current].frame)
            revealCurrent = false
        }
    }
    private func menuTabs(){
        guard let owner else {return}
        let menu = NSMenu()
        for (index,tab) in owner.tabs.enumerated(){
            let entry = NSMenuItem(title:tab.url.path,action:#selector(selectTab(_:)),keyEquivalent:"")
            entry.target = self
            entry.tag = index
            entry.state = current == index ? .on:.off
            menu.addItem(entry)
        }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:29),in:list)
    }
    @objc private func selectTab(_ item:NSMenuItem){owner?.switchTab(item.tag)}
}

extension Explorer {
    @objc func nextTab(){if tabs.count > 1 {switchTab((active+1)%tabs.count)}}
    @objc func previousTab(){if tabs.count > 1 {switchTab((active+tabs.count-1)%tabs.count)}}
}
