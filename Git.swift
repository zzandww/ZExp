import Foundation

struct GitFailure:LocalizedError {
    var errorDescription:String?
    init(_ message:String){ errorDescription = message }
}
func git(_ cwd:URL,_ args:[String]) throws -> String {
    let p = Process(), pipe = Pipe(), errors = Pipe()
    p.executableURL = URL(fileURLWithPath:"/usr/bin/git")
    p.arguments = ["--no-optional-locks","--literal-pathspecs","-c","color.ui=false","-c","core.fsmonitor=false","-C",cwd.path]+args
    p.standardOutput = pipe
    p.standardError = errors
    p.standardInput = FileHandle.nullDevice
    p.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT":"0","LC_ALL":"C"]){_,b in b}
    try p.run()
    // Keep warnings away from machine-readable Git output and drain both pipes concurrently.
    let diagnostics = NSMutableData()
    let reader = DispatchWorkItem {
        diagnostics.append(errors.fileHandleForReading.readDataToEndOfFile())
    }
    DispatchQueue.global(qos:.utility).async(execute:reader)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    reader.wait()
    p.waitUntilExit()
    let result = String(decoding:data,as:UTF8.self)
    if p.terminationStatus != 0 {
        let message = String(decoding:diagnostics as Data,as:UTF8.self) + result
        throw GitFailure(redactGitURLs(message.isEmpty ? "Git 操作失败 (\(p.terminationStatus))" : message))
    }
    return result
}
func physicalPath(_ u:URL)->String {
    guard let ptr = realpath(u.path,nil) else {return u.path}
    defer {free(ptr)}
    return String(cString:ptr)
}
struct Repo {
    var root:URL
    var branch:String
    var upstreamStatus = ""
    var detached:Bool {branch == "HEAD (no branch)"}
    var changes = [String:String]()
    var staged = 0
    var unborn:Bool
    init(_ dir:URL,allUntracked:Bool = false)throws {
        let path = try git(dir,["rev-parse","--show-toplevel"]).dropLast()
        root = URL(fileURLWithPath:String(path),isDirectory:true)
        let lines = try git(root,["status","-z","--porcelain=v1","--branch","--no-renames",allUntracked ? "--untracked-files=all":"--untracked-files=normal"]).split(separator:"\0")
        guard let title = lines.first,title.hasPrefix("## ") else {throw GitFailure("无法读取 Git 状态")}
        unborn = title.hasPrefix("## No commits yet on ")
        branch = String(title.dropFirst(3)).replacingOccurrences(of:"No commits yet on ",with:"").components(separatedBy:"...")[0]
        if let start = title.range(of:" ["), title.hasSuffix("]") {
            upstreamStatus = title[start.upperBound...].dropLast()
                .replacingOccurrences(of:"ahead ",with:"↑")
                .replacingOccurrences(of:"behind ",with:"↓")
                .replacingOccurrences(of:", ",with:"  ")
                .replacingOccurrences(of:"gone",with:"上游已删除")
        }
        for line in lines.dropFirst() where line.count >= 4 {
            let code = String(line.prefix(2))
            let key = root.appendingPathComponent(String(line.dropFirst(3))).path
            changes[key] = code
            if code.first != " " && code.first != "?" {staged += 1}
        }
    }
    func summary(_ urls:[URL])->[String:String] {
        var output = [String:String]()
        guard let u = urls.first else {return output}
        let prefix = physicalPath(u.deletingLastPathComponent())+"/"
        for (path,code) in changes where path.hasPrefix(prefix) {
            let relative = path.dropFirst(prefix.count)
            let name = String(relative.prefix{$0 != "/"})
            let value:String
            if ["DD","AU","UD","UA","DU","AA","UU"].contains(code) {value = "冲突"}
            else if code == "??" {value = "未跟踪"}
            else if code.first != " " {value = code.last == " " ? "已暂存":"部分暂存"}
            else {value = code.last == "D" ? "已删除":"已修改"}
            output[name] = output[name].map{$0 == value ? value:"多种变更"} ?? value
        }
        return output
    }
    func paths(_ urls:[URL])throws->[String] {
        let prefix = root.path+"/"
        return try urls.map {
            let path = physicalPath($0.deletingLastPathComponent())+"/"+$0.lastPathComponent
            guard path.hasPrefix(prefix) else {throw GitFailure("项目不在当前仓库中")}
            return String(path.dropFirst(prefix.count))
        }
    }
    func stage(_ urls:[URL],undo:Bool)throws ->String {
        guard !urls.isEmpty else {throw GitFailure("请先选择要操作的项目")}
        let command = undo ? (unborn ? ["rm","--cached","-r","--ignore-unmatch"]:["restore","--staged"]) : ["add","-A"]
        return try git(root,command+["--"]+paths(urls))
    }
    func diff(_ urls:[URL])throws ->String {
        let args = ["diff","--no-ext-diff","--no-textconv","--"] + (try paths(urls))
        let work = try git(root,args)
        let index = try git(root,["diff","--cached"]+args.dropFirst())
        let overview = try git(root,["-c","core.quotePath=false","status","--short","--"]+paths(urls))
        return overview+"\n已暂存\n"+index+"\n工作区\n"+work
    }
}

// Remote URLs can contain embedded credentials. Keep them out of alerts and tooltips.
func redactGitURLs(_ text:String)->String {
    text.replacingOccurrences(of:#"([A-Za-z][\w+.-]*://)[^/\s]*@"#,with:"$1",options:.regularExpression)
        .replacingOccurrences(of:#"([A-Za-z][\w+.-]*://[^\s?'"]+)\?[^\s'"]*"#,with:"$1",options:.regularExpression)
}

struct BranchList {
    let local:[String]
    let remote:[String]
    let remotes:[String]

    init(_ repo:Repo)throws {
        remotes = try repo.remotes()
        let refs = try git(repo.root,["for-each-ref","--sort=refname","--format=%(refname)%09%(symref)","refs/heads","refs/remotes"])
        let names = refs.split(separator:"\n").filter{$0.hasSuffix("\t")}.map{$0.dropLast()}
        local = names.filter{$0.hasPrefix("refs/heads/")}.map{String($0.dropFirst("refs/heads/".count))}
        remote = names.filter{$0.hasPrefix("refs/remotes/")}.map{String($0.dropFirst("refs/remotes/".count))}
    }

    func localName(for tracking:String)->String {
        let prefix = remotes.filter{tracking.hasPrefix($0+"/")}.max{$0.count < $1.count}
        return prefix.map{String(tracking.dropFirst($0.count+1))} ?? tracking
    }
}

enum BranchChoice {
    case local(String)
    case tracking(String,String)
    case create(String)
}

extension Repo {
    func remotes()throws->[String] {
        try git(root,["remote"]).split(separator:"\n").map(String.init)
    }
    func config(_ key:String)->String? {
        guard let value = try? git(root,["config","--get",key]), !value.isEmpty else { return nil }
        return String(value.dropLast())
    }
    func checkCurrentBranch()throws {
        let value = try? git(root,["symbolic-ref","--quiet","HEAD"])
        guard detached ? value == nil : value == "refs/heads/"+branch+"\n" else {
            throw GitFailure("当前分支已改变，请刷新后重试。")
        }
    }
    func validateBranch(_ name:String)throws {
        guard !name.isEmpty, name != "HEAD", !name.hasPrefix("-"),
              (try? git(root,["check-ref-format","refs/heads/"+name])) != nil else {
            throw GitFailure("分支名称无效。请输入类似 feature/search 的名称。")
        }
    }
    func switchBranch(_ choice:BranchChoice)throws {
        try checkCurrentBranch()
        var args = ["switch","--no-guess","--no-overwrite-ignore","--no-recurse-submodules"]
        switch choice {
        case .local(let name):
            try validateBranch(name)
            args += ["--",name]
        case .tracking(let remote,let name):
            try validateBranch(name)
            args += ["--track","-c",name,"--","refs/remotes/"+remote]
        case .create(let name):
            try validateBranch(name)
            args += ["--no-track","-c",name]
        }
        _ = try git(root,args)
    }
    func fetch(_ remote:String)throws {
        guard try remotes().contains(remote) else {throw GitFailure("远端已改变，请刷新后重试。")}
        _ = try git(root,["fetch","--no-recurse-submodules","--no-prune","--",remote])
    }
}

struct SyncPlan {
    let repo:Repo
    let push:Bool
    let remotes:[String]
    let preferred:String
    let upstream:String?
    let target:String
    let head:String
    let endpoints:[String:[String]]

    init(_ r:Repo,push:Bool)throws {
        guard !r.detached else {throw GitFailure("当前处于分离 HEAD 状态，请先切换到本地分支。")}
        guard !r.unborn || !push else {throw GitFailure("当前分支还没有提交。请先创建一次提交，再推送。")}
        try r.checkCurrentBranch()
        repo = r
        self.push = push
        let names = try r.remotes()
        guard let first = names.first else {throw GitFailure("仓库没有配置远端。请先在仓库中使用 git remote add 添加远端。")}
        remotes = names
        let tracking = r.config("branch."+r.branch+".remote")
        let mergeRef = r.config("branch."+r.branch+".merge")
        upstream = mergeRef == nil ? nil : tracking
        let pushRemote = push ? r.config("branch."+r.branch+".pushRemote") ?? r.config("remote.pushDefault") : nil
        let defaultName = pushRemote ?? tracking
        preferred = defaultName.flatMap{names.contains($0) ? $0 : nil} ?? (names.contains("origin") ? "origin" : first)
        if preferred == tracking, let ref = mergeRef, ref.hasPrefix("refs/heads/") {
            target = String(ref.dropFirst("refs/heads/".count))
        } else {target = r.branch}
        head = r.unborn ? "" : try git(r.root,["rev-parse","--verify","HEAD"]).trimmingCharacters(in:.newlines)
        var urls = [String:[String]]()
        for name in names { urls[name] = try Self.urls(r,name,push) }
        endpoints = urls
    }
    private static func urls(_ repo:Repo,_ name:String,_ push:Bool)throws->[String] {
        try git(repo.root,["remote","get-url"]+(push ? ["--push","--all"]:[])+["--",name])
            .split(separator:"\n").map(String.init)
    }
    func run(remote:String,branch:String)throws->String {
        try repo.validateBranch(branch)
        try repo.checkCurrentBranch()
        guard let urls = endpoints[remote], !urls.isEmpty, try Self.urls(repo,remote,push) == urls else {
            throw GitFailure("远端配置已改变，请重新确认。")
        }
        let current = (try? git(repo.root,["rev-parse","--verify","HEAD"]))?.trimmingCharacters(in:.newlines) ?? ""
        guard current == head else {throw GitFailure("本地提交已改变，请重新确认。")}
        let destination = "refs/heads/"+branch
        if push {
            var args = ["push","--porcelain","--no-force","--no-follow-tags","--no-recurse-submodules"]
            if upstream == nil {args.append("--set-upstream")}
            args += ["--",remote,"refs/heads/"+repo.branch+":"+destination]
            return redactGitURLs(try git(repo.root,args))
        }
        return redactGitURLs(try git(repo.root,["pull","--ff-only","--no-rebase","--no-autostash",
                                               "--no-recurse-submodules","--",remote,destination]))
    }
}

struct Change:Equatable {
    let path:String
    let staged:Bool
    let code:Character
    var url:URL {URL(fileURLWithPath:path)}
    var title:String {
        switch code {
        case "A":return "新增"
        case "D":return "删除"
        case "?":return "未跟踪"
        case "U":return "冲突"
        case "T":return "类型"
        default:return "修改"
        }
    }
}
extension Repo {
    var changeList:[Change] {
        var list = [Change]()
        for (path,code) in changes {
            if ["DD","AU","UD","UA","DU","AA","UU"].contains(code) {
                list.append(Change(path:path,staged:false,code:"U"))
                continue
            }
            if let index = code.first, index != " ", index != "?" {
                list.append(Change(path:path,staged:true,code:index))
            }
            if let work = code.last,work != " " {
                list.append(Change(path:path,staged:false,code:work))
            }
        }
        return list.sorted{$0.path.localizedStandardCompare($1.path) == .orderedAscending}
    }
    func patch(_ c:Change)throws->String {
        if c.code == "?" {
            let v = try c.url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard v.isRegularFile == true,v.isSymbolicLink != true else {return "未跟踪的目录或链接"}
            guard (v.fileSize ?? 0) <= 500000 else {return "文件较大，暂不显示内容。"}
            let data = try Data(contentsOf:c.url)
            guard !data.contains(0),let s = String(data:data,encoding:.utf8) else {return "二进制文件或非 UTF-8 文本"}
            if s.isEmpty {return "空文件"}
            var lines = s.components(separatedBy:"\n")
            if lines.last == "" {lines.removeLast()}
            return "@@ -0,0 +1,\(lines.count) @@\n"+lines.map{"+"+$0}.joined(separator:"\n")
        }
        let args = ["diff","--no-color","--no-renames","--no-ext-diff","--no-textconv"]+(c.staged ? ["--cached"]:[])+["--"]
        return try git(root,args+paths([c.url]))
    }
}

extension Repo {
    func stagedSnapshot()throws->String {
        try checkCurrentBranch()
        return try git(root,["diff","--cached","--raw","--no-abbrev","--no-renames","-z","--"])
    }
    func commitReviewed(_ message:String,snapshot:String)throws->String {
        guard !message.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {throw GitFailure("请填写提交标题。")}
        guard !snapshot.isEmpty,try stagedSnapshot() == snapshot else {
            throw GitFailure("暂存区已改变。请刷新并重新核对文件后再提交。")
        }
        return try git(root,["commit","-m",message])
    }
}
