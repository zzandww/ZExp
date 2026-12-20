import AppKit

extension Explorer {
    func prepareGit<T>(_ work:@escaping (Repo)throws->T,then:@escaping (T)->Void) {
        guard !busy,let r = repo else {return}
        let id = generation
        busy = true
        progressText = "正在读取 Git 信息…"
        update()
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result {try work(r)}
            DispatchQueue.main.async {
                self.busy = false
                self.progressText = ""
                self.update()
                guard self.generation == id, self.repo?.branch == r.branch else {return}
                do {then(try result.get())} catch {self.warn(error.localizedDescription)}
            }
        }
    }
    @objc func pull(){syncGit(push:false)}
    @objc func push(){syncGit(push:true)}
    func syncGit(push:Bool){
        prepareGit({try SyncPlan($0,push:push)}) {plan in
            let action = push ? "推送":"拉取"
            let a = NSAlert()
            a.messageText = push ? "推送本地分支 "+plan.repo.branch : "拉取到 "+plan.repo.branch
            let tip = push ? "仅推送已提交的内容（\(plan.head.prefix(9))）。"+(plan.upstream == nil ? "成功后将设置上游分支。":"") : "仅允许快进。两边历史分叉时会停止，不会自动合并。"
            a.informativeText = plan.repo.root.path+"\n"+tip
            let panel = NSView(frame:NSRect(x:0,y:0,width:468,height:82))
            let remote = NSPopUpButton(frame:NSRect(x:78,y:46,width:390,height:28))
            for name in plan.remotes {
                let destination = (plan.endpoints[name] ?? []).map(redactGitURLs).joined(separator:"，")
                remote.addItem(withTitle:name+"   ·   "+destination)
                remote.lastItem?.toolTip = destination
            }
            remote.selectItem(at:plan.remotes.firstIndex(of:plan.preferred) ?? 0)
            let target = NSTextField(frame:NSRect(x:80,y:6,width:386,height:26))
            target.stringValue = plan.target
            for (name,y) in [("远端",52),("远端分支",11)] {
                let l = label(name); l.frame = NSRect(x:0,y:y,width:74,height:18);panel.addSubview(l)
            }
            panel.addSubview(remote);panel.addSubview(target)
            a.accessoryView = panel
            a.addButton(withTitle:action)
            a.addButton(withTitle:"取消")
            guard a.runModal() == .alertFirstButtonReturn,remote.indexOfSelectedItem >= 0 else {return}
            let name = plan.remotes[remote.indexOfSelectedItem], ref = target.stringValue
            self.gitTask(action+"结果",progress:"正在"+action+" "+name+"/"+ref+"…",reload:!push){_,_ in
                try plan.run(remote:name,branch:ref)
            }
        }
    }
    @objc func branches(){
        prepareGit(BranchList.init) { list in
            guard let r = self.repo,let anchor = self.buttons["分支"] else {return}
            let menu = NSMenu()
            menu.autoenablesItems = false
            @MainActor func option(_ title:String,_ choice:BranchChoice)->NSMenuItem {
                let i = self.item(title,#selector(self.chooseBranch(_:)))
                i.representedObject = choice
                return i
            }
            menu.addItem(option("新建并切换分支…",.create("")))
            for remote in list.remotes {
                let i = self.item("获取远端分支  ·  "+remote,#selector(self.fetchRemote(_:)))
                i.representedObject = remote
                menu.addItem(i)
            }
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title:"本地分支"))
            for name in list.local + (r.unborn ? [r.branch]:[]) {
                let i = option(name,.local(name))
                if name == r.branch {i.state = .on; i.isEnabled = false}
                menu.addItem(i)
            }
            if !list.remote.isEmpty {
                menu.addItem(.separator());menu.addItem(.sectionHeader(title:"远端分支 · 创建跟踪分支"))
                for name in list.remote {
                    menu.addItem(option(name,.tracking(name,list.localName(for:name))))
                }
            }
            menu.popUp(positioning:nil,at:NSPoint(x:0,y:anchor.bounds.height),in:anchor)
        }
    }
    @objc func fetchRemote(_ item:NSMenuItem){
        guard let remote = item.representedObject as? String else {return}
        gitTask("获取完成",progress:"正在获取 "+remote+"…"){r,_ in
            try r.fetch(remote)
            return "已更新 "+remote+" 的远端跟踪分支。可在「分支」菜单中查看。"
        }
    }
    @objc func chooseBranch(_ item:NSMenuItem){
        guard let choice = item.representedObject as? BranchChoice,let r = repo else {return}
        let action:BranchChoice
        switch choice {
        case .local(let name):
            if !r.changes.isEmpty {
                let a = NSAlert()
                a.messageText = "切换到 "+name+"？"
                a.informativeText = "当前有 \(r.changes.count) 项变更。可保留的改动会带到新分支，发生覆盖冲突时将停止。"
                a.addButton(withTitle:"切换");a.addButton(withTitle:"取消")
                guard a.runModal() == .alertFirstButtonReturn else {return}
            }
            action = choice
        case .tracking(let remote,let suggested):
            guard let name = prompt("跟踪 "+remote+" 的本地分支名",suggested,branchName:true) else {return}
            action = .tracking(remote,name)
        case .create:
            guard let name = prompt("从当前版本创建分支","",branchName:true) else {return}
            action = .create(name)
        }
        gitTask(progress:"正在切换分支…",reload:true){repo,_ in
            try repo.switchBranch(action)
            return ""
        }
    }
}

extension Explorer {
    @objc func ignoreSelection(){
        guard let repo,!selected.isEmpty else {return}
        addIgnore(repo,selected.map{$0.url})
    }
    func addIgnore(_ r:Repo,_ urls:[URL],completion:@escaping ()->Void = {}){
        guard !busy,!urls.isEmpty else {return}
        busy = true
        progressText = "正在检查 Git 跟踪状态…"
        update()
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result {try GitIgnorePlan(r,urls)}
            DispatchQueue.main.async {
                defer {
                    self.busy = false
                    self.progressText = ""
                    self.update()
                    completion()
                }
                do {
                    let plan = try result.get()
                    let alert = NSAlert()
                    alert.messageText = plan.rules.isEmpty ? "忽略规则已存在":"将 \(plan.rules.count) 条规则加入 .gitignore？"
                    var content = "仓库  "+r.root.path
                    if plan.trackedCount > 0 {
                        alert.alertStyle = .warning
                        content += "\n\n所选项目中有 \(plan.trackedCount) 个已跟踪文件。添加规则后，Git 仍会跟踪这些文件，暂存内容也会保留。"
                    }
                    if plan.rules.isEmpty {alert.informativeText = content;alert.runModal();return}
                    alert.informativeText = content+"\n\n以下规则只匹配指定路径。确认后写入仓库根目录，不会自动暂存或提交。"
                    let scroll = NSTextView.scrollableTextView()
                    scroll.frame = NSRect(x:0,y:0,width:420,height:min(190,max(55,CGFloat(plan.rules.count)*19+18)))
                    let view = scroll.documentView as! NSTextView
                    view.isEditable = false
                    view.textContainerInset = NSSize(width:6,height:6)
                    view.font = .monospacedSystemFont(ofSize:12,weight:.regular)
                    view.string = plan.rules.joined(separator:"\n")
                    alert.accessoryView = scroll
                    alert.addButton(withTitle:"添加规则")
                    alert.addButton(withTitle:"取消")
                    guard alert.runModal() == .alertFirstButtonReturn else {return}
                    try plan.apply()
                    self.refresh()
                } catch {self.warn(error.localizedDescription)}
            }
        }
    }
}
