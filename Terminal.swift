import AppKit
@preconcurrency import SwiftTerm

final class Console:NSObject,LocalProcessTerminalViewDelegate {
    weak var owner:Explorer?
    let panel = NSStackView(), host = NSView()
    let picker = NSPopUpButton()
    var sessions = [LocalProcessTerminalView]()
    var sequence = 0
    func setup(_ explorer:Explorer){
        owner = explorer
        panel.orientation = .vertical
        panel.spacing = 3
        picker.target = self
        picker.action = #selector(select)
        picker.widthAnchor.constraint(equalToConstant:350).isActive = true
        let bar = row([NSImageView(image:NSImage(systemSymbolName:"terminal",accessibilityDescription:"终端")!),picker,NSView(),
            Button("plus","新会话","从文件列表所在目录启动"){[weak self] in
                guard let self, let owner = self.owner else {return}
                self.start(owner.current)
            },
            Button("trash","","结束当前会话"){[weak self] in self?.stop()},
            Button("chevron.down","","隐藏终端"){[weak self] in self?.hide()}])
        panel.addArrangedSubview(bar);panel.addArrangedSubview(host)
        bar.widthAnchor.constraint(equalTo:panel.widthAnchor,constant:-26).isActive = true
        host.widthAnchor.constraint(equalTo:panel.widthAnchor).isActive = true
        panel.heightAnchor.constraint(equalTo:explorer.window.contentView!.heightAnchor,multiplier:0.36).isActive = true
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(srgbRed:0.112,green:0.112,blue:0.12,alpha:1).cgColor
        host.layer?.cornerRadius = 14
        host.layer?.masksToBounds = true
    }
    func start(_ dir:URL){
        guard let owner else {return}
        sequence += 1
        panel.isHidden = false
        owner.window.contentView?.layoutSubtreeIfNeeded()
        let t = LocalProcessTerminalView(frame:host.bounds)
        t.processDelegate = self
        t.font = .monospacedSystemFont(ofSize:13,weight:.regular)
        t.nativeBackgroundColor = NSColor(srgbRed:0.112,green:0.112,blue:0.12,alpha:1)
        t.nativeForegroundColor = NSColor(white:0.93,alpha:1)
        t.autoresizingMask = [.width,.height]
        sessions.append(t)
        picker.addItem(withTitle:"\(sequence)   "+dir.path)
        picker.selectItem(at:sessions.count-1)
        select()
        t.startProcess(executable:"/bin/zsh",args:["-l"],currentDirectory:dir.path)
    }
    @objc func select(){
        guard sessions.indices.contains(picker.indexOfSelectedItem),let owner else {return}
        panel.isHidden = false
        owner.window.contentView?.layoutSubtreeIfNeeded()
        let t = sessions[picker.indexOfSelectedItem]
        host.subviews.forEach{$0.removeFromSuperview()}
        host.addSubview(t)
        t.frame = host.bounds
        owner.window.makeFirstResponder(t)
        owner.buttons["终端"]?.contentTintColor = .controlAccentColor
    }
    func hide(){
        panel.isHidden = true
        owner?.buttons["终端"]?.contentTintColor = nil
        owner?.refresh()
    }
    func stop(){
        let i = picker.indexOfSelectedItem
        guard sessions.indices.contains(i) else {return}
        let a = NSAlert()
        a.messageText = "结束当前终端会话？"
        a.informativeText = "正在运行的命令可能会被中断。隐藏面板可以保留会话。"
        a.addButton(withTitle:"结束");a.addButton(withTitle:"取消")
        let t = sessions[i]
        if a.runModal() == .alertFirstButtonReturn {t.terminate()}
    }
    func sizeChanged(source:LocalProcessTerminalView,newCols:Int,newRows:Int){}
    func setTerminalTitle(source:LocalProcessTerminalView,title:String){}
    func hostCurrentDirectoryUpdate(source:TerminalView,directory:String?){}
    func processTerminated(source:TerminalView,exitCode:Int32?) {
        guard let i = sessions.firstIndex(where:{$0 === source}) else {return}
        let selected = picker.indexOfSelectedItem
        source.removeFromSuperview()
        sessions.remove(at:i)
        picker.removeItem(at:i)
        if sessions.isEmpty {hide()}
        else if selected == i {
            picker.selectItem(at:min(i,sessions.count-1))
            if !panel.isHidden {select()}
        }
    }
    func processFailedToStart(source:TerminalView,error:LocalProcessError){
        processTerminated(source:source,exitCode:nil)
        owner?.warn(error.localizedDescription)
    }
    func canClose()->Bool {
        if sessions.isEmpty {return true}
        let a = NSAlert()
        a.messageText = "退出并结束 \(sessions.count) 个终端会话？"
        a.informativeText = "仍在运行的命令可能会被中断。"
        a.addButton(withTitle:"取消");a.addButton(withTitle:"退出")
        guard a.runModal() == .alertSecondButtonReturn else {return false}
        let old = sessions
        sessions.removeAll()
        for terminal in old {terminal.processDelegate = nil;terminal.terminate()}
        return true
    }
}

extension Explorer {
    var terminalDirectory:URL {selected.first.flatMap{$0.folder ? $0.url : nil} ?? current}
    @objc func terminalHere(){console.start(terminalDirectory)}
    @objc func toggleTerminal(){
        if !console.panel.isHidden {console.hide()}
        else if console.sessions.isEmpty {console.start(current)}
        else {console.select()}
    }
    @objc func systemTerminal(){
        guard let url = ws.urlForApplication(withBundleIdentifier:"com.apple.Terminal") else {
            warn("找不到系统终端");return
        }
        ws.open([terminalDirectory],withApplicationAt:url,configuration:NSWorkspace.OpenConfiguration()) {_,error in
            if let error {DispatchQueue.main.async {self.warn(error.localizedDescription)}}
        }
    }
}
