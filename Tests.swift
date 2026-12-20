import Foundation
@main struct Tests {
    static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dir)}
        func run(_ args:String...)throws { _ = try git(dir,args) }
        try run("init","-q")
        try run("config","user.email","test@example.invalid")
        try run("config","user.name","ZExp Test")
        let u = dir.appendingPathComponent("测试 file.txt")
        try "abc\n".write(to:u,atomically:true,encoding:.utf8)
        var r = try Repo(dir)
        precondition(r.summary([u])[u.lastPathComponent] == "未跟踪")
        _ = try r.stage([u],undo:false)
        _ = try r.stage([u],undo:true)
        _ = try r.stage([u],undo:false)
        try run("commit","-qm","initial")
        try "def\n".write(to:u,atomically:true,encoding:.utf8)
        r = try Repo(dir)
        precondition(r.summary([u])[u.lastPathComponent] == "已修改")
        let diff = try r.diff([u])
        precondition(diff.contains("+def"))
        _ = try r.stage([u],undo:false)
        r = try Repo(dir)
        precondition(r.staged == 1)
        _ = try r.stage([u],undo:true)
        try transfer(u,to:dir,move:false)
        let copy = dir.appendingPathComponent("测试 file - 副本.txt")
        let folder = dir.appendingPathComponent("folder",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false)
        try transfer(copy,to:folder,move:true)
        try fm.moveItem(at:folder.appendingPathComponent(copy.lastPathComponent),to:folder.appendingPathComponent("renamed"))
        do {try transfer(folder,to:folder,move:false);fatalError()} catch {}
        let renamed = folder.appendingPathComponent("renamed")
        r = try Repo(folder)
        precondition(r.summary([folder])["folder"] == "未跟踪")
        _ = try r.stage([renamed],undo:false)
        r = try Repo(folder)
        precondition(r.summary([renamed])["renamed"] == "已暂存")
        try "more".write(to:renamed,atomically:true,encoding:.utf8)
        r = try Repo(folder)
        precondition(r.summary([renamed])["renamed"] == "部分暂存")
        let parts = r.changeList.filter{$0.url.lastPathComponent == "renamed"}
        precondition(parts.count == 2)
        let index = try r.patch(parts.first{$0.staged}!)
        let work = try r.patch(parts.first{!$0.staged}!)
        precondition(index.contains("+def") && work.contains("+more"))
        let hidden = folder.appendingPathComponent(".hidden")
        try "abc".write(to:hidden,atomically:true,encoding:.utf8)
        try fm.createSymbolicLink(at:folder.appendingPathComponent("cycle"),withDestinationURL:dir)
        let count = FolderSize.calculate(folder,cancelled:{false})
        precondition(count?.bytes == 7 && count?.partial == false)
        precondition(FolderSize.calculate(folder,cancelled:{true}) == nil)
        let all = try Repo(dir,allUntracked:true)
        let added = try all.patch(all.changeList.first{$0.url.lastPathComponent == ".hidden"}!)
        precondition(added.contains("+abc"))
        try fm.removeItem(at:u)
        let deleted = try Repo(dir)
        let d = deleted.changeList.first{$0.code == "D"}!
        _ = try deleted.stage([d.url],undo:false)
        let stagedDelete = try Repo(dir)
        precondition(stagedDelete.changeList.contains{$0.code == "D" && $0.staged})
        try testChangeTree(stagedDelete.root)
        let reviewed = try stagedDelete.stagedSnapshot()
        _ = try stagedDelete.stage([renamed],undo:false)
        do {_ = try stagedDelete.commitReviewed("stale",snapshot:reviewed);fatalError()} catch is GitFailure {}
        let updated = try stagedDelete.stagedSnapshot()
        do {_ = try stagedDelete.commitReviewed("  ",snapshot:updated);fatalError()} catch is GitFailure {}
        try "not staged".write(to:renamed,atomically:true,encoding:.utf8)
        _ = try stagedDelete.commitReviewed("标题\n\n详细说明",snapshot:updated)
        let title = try git(dir,["log","-1","--format=%B"])
        let content = try git(dir,["show","HEAD:folder/renamed"])
        precondition(title.hasPrefix("标题\n\n详细说明") && content == "more")
        try testSync()
        print("OK")
    }
    static func testChangeTree(_ root:URL) throws {
        let a = Change(path:root.path+"/可见/src/a",staged:true,code:"A")
        let b = Change(path:a.path,staged:false,code:"M")
        let c = Change(path:root.path+"/可见/src2/b",staged:false,code:"?")
        let all = [a,b,c]
        let tree = ChangeNode.make(all,root:root,tree:true,query:"")
        precondition(tree.count == 2 && tree[0].files() == [a] && tree[1].count == 2)
        precondition(tree[0].children[0].key != tree[1].children[0].key)
        precondition(tree[1].children[0].children[0].files() == [b])
        let flat = ChangeNode.make(all,root:root,tree:false,query:"SRC2")
        precondition(flat.count == 1 && flat[0].children.first?.change == c)
        let fm = FileManager.default
        let repo = try Repo(root)
        let file = root.appendingPathComponent("a [x]*?.txt")
        let folder = root.appendingPathComponent("测试目录")
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let nested = folder.appendingPathComponent("nested.txt")
        let twin = root.appendingPathComponent("a xBBB.txt")
        let tracked = root.appendingPathComponent("folder/renamed")
        for url in [file,nested,twin] {try Data().write(to:url)}
        let add = try GitIgnorePlan(repo,[file,folder,file,tracked])
        precondition(add.rules.count == 3 && add.trackedCount == 1)
        try add.apply()
        let ignored = try git(root,["ls-files","--others","--ignored","--exclude-standard","-z","--",file.lastPathComponent,"测试目录/nested.txt",twin.lastPathComponent,"folder/renamed"]).split(separator:"\0")
        precondition(ignored.map(String.init) == [file.lastPathComponent,"测试目录/nested.txt"])
        let again = try GitIgnorePlan(repo,[folder,file])
        precondition(again.rules.isEmpty)
        let pending = try GitIgnorePlan(repo,[twin])
        try "# note\r\nkeep".write(to:add.file,atomically:true,encoding:.utf8)
        do {try pending.apply();fatalError()} catch is GitFailure {}
        try GitIgnorePlan(repo,[folder]).apply()
        let preserved = try String(contentsOf:add.file,encoding:.utf8)
        precondition(preserved == "# note\r\nkeep\r\n/测试目录/\r\n")
        try fm.removeItem(at:add.file)
        try fm.createSymbolicLink(at:add.file,withDestinationURL:twin)
        do {_ = try GitIgnorePlan(repo,[file]);fatalError()} catch is GitFailure {}
    }
    static func testSync() throws {
        let fm = FileManager.default
        let sandbox = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:sandbox,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:sandbox)}
        let server = sandbox.appendingPathComponent("test.git")
        let a = sandbox.appendingPathComponent("local")
        let b = sandbox.appendingPathComponent("second")
        func run(_ cwd:URL,_ args:String...)throws { _ = try git(cwd,args) }
        func identity(_ cwd:URL)throws {
            try run(cwd,"config","user.name","ZExp Test")
            try run(cwd,"config","user.email","test@example.invalid")
        }
        func commit(_ cwd:URL,_ contents:String)throws {
            try contents.write(to:cwd.appendingPathComponent("test.txt"),atomically:true,encoding:.utf8)
            try run(cwd,"add","test.txt")
            try run(cwd,"commit","-qm",contents)
        }
        func rejected(_ action:()throws->Void) throws {
            do {try action();fatalError("expected Git to reject the operation")} catch is GitFailure {}
        }
        try run(sandbox,"init","-q","--bare","-b","main",server.path)
        try run(sandbox,"init","-q","-b","main",a.path)
        try identity(a)
        try rejected {_ = try SyncPlan(Repo(a),push:true)}
        try commit(a,"root")
        try rejected {_ = try SyncPlan(Repo(a),push:false)}
        try run(a,"remote","add","origin",server.path)
        let initial = try SyncPlan(Repo(a),push:true)
        precondition(initial.preferred == "origin" && initial.target == "main" && initial.upstream == nil)
        _ = try initial.run(remote:"origin",branch:"main")
        let tracking = try SyncPlan(Repo(a),push:true)
        precondition(tracking.upstream == "origin")
        try run(sandbox,"clone","-q",server.path,b.path)
        try identity(b)
        try commit(b,"second")
        try run(b,"push","origin","main")
        let pull = try SyncPlan(Repo(a),push:false)
        _ = try pull.run(remote:pull.preferred,branch:pull.target)
        let pulled = try String(contentsOf:a.appendingPathComponent("test.txt"),encoding:.utf8)
        precondition(pulled == "second")
        try rejected {_ = try tracking.run(remote:"origin",branch:"main")}
        try run(b,"switch","-c","feature/demo")
        try commit(b,"remote branch")
        try run(b,"push","origin","feature/demo")
        try Repo(a).fetch("origin")
        let list = try BranchList(Repo(a))
        precondition(list.local == ["main"] && list.remote.contains("origin/feature/demo"))
        let name = list.localName(for:"origin/feature/demo")
        precondition(name == "feature/demo")
        try Repo(a).switchBranch(.tracking("origin/feature/demo",name))
        let feature = try Repo(a)
        precondition(feature.branch == name)
        let file = a.appendingPathComponent("test.txt")
        try "keep local".write(to:file,atomically:true,encoding:.utf8)
        try rejected {try feature.switchBranch(.local("main"))}
        let kept = try String(contentsOf:file,encoding:.utf8)
        precondition(kept == "keep local")
        try commit(a,"feature work")
        try feature.switchBranch(.local("main"))
        try Repo(a).switchBranch(.create("topic/测试"))
        let topic = try SyncPlan(Repo(a),push:true)
        _ = try topic.run(remote:"origin",branch:"topic/custom")
        let custom = try SyncPlan(Repo(a),push:false)
        precondition(custom.target == "topic/custom")
        try Repo(a).switchBranch(.local("main"))
        try run(b,"switch","main")
        try commit(b,"upstream divergence")
        try run(b,"push","origin","main")
        try commit(a,"local divergence")
        let localTip = try git(a,["rev-parse","HEAD"])
        let remoteTip = try git(server,["rev-parse","HEAD"])
        try rejected {_ = try SyncPlan(Repo(a),push:false).run(remote:"origin",branch:"main")}
        try rejected {_ = try SyncPlan(Repo(a),push:true).run(remote:"origin",branch:"main")}
        let tips = try (git(a,["rev-parse","HEAD"]),git(server,["rev-parse","HEAD"]))
        precondition(tips.0 == localTip && tips.1 == remoteTip)
        let diverged = try Repo(a)
        precondition(diverged.upstreamStatus == "↑1  ↓1")
        try run(a,"switch","--detach")
        try rejected {_ = try SyncPlan(Repo(a),push:true)}
        try Repo(a).switchBranch(.local("main"))
        precondition(redactGitURLs("https://user:key@host/project?token=abc") == "https://host/project")
    }
}
