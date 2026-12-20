import Foundation

struct GitIgnorePlan {
    let repo:Repo
    let file:URL
    let rules:[String]
    let trackedCount:Int
    private let original:Data?

    private static func read(_ file:URL)throws->Data? {
        let info:[FileAttributeKey:Any]
        do {info = try FileManager.default.attributesOfItem(atPath:file.path)}
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {return nil}
        guard info[.type] as? FileAttributeType == .typeRegular else {
            throw GitFailure(".gitignore 不是普通文件，已停止写入。")
        }
        let data = try Data(contentsOf:file)
        guard !data.contains(0) else {throw GitFailure("无法安全追加到此 .gitignore 文件。")}
        return data
    }
    init(_ repo:Repo,_ urls:[URL])throws {
        self.repo = repo
        file = repo.root.appendingPathComponent(".gitignore")
        original = try Self.read(file)
        let text = String(decoding:original ?? Data(),as:UTF8.self)
        var existing = Set(text.components(separatedBy:.newlines))
        let paths = try repo.paths(urls)
        var pending = [String]()
        for (url,path) in zip(urls,paths) {
            let parts = path.split(separator:"/")
            guard !parts.isEmpty,!parts.contains(".."),!parts.contains("."),
                  !parts.contains(where:{$0.lowercased() == ".git"}),path.lowercased() != ".gitignore",
                  !path.contains(where:{$0.isNewline}) else {throw GitFailure("无法为所选路径生成安全的忽略规则。\n"+path)}
            let info = try FileManager.default.attributesOfItem(atPath:url.path)
            var pattern = "/"
            for ch in path.unicodeScalars {
                if "\\*?[] ".unicodeScalars.contains(ch) {pattern += "\\"}
                pattern.unicodeScalars.append(ch)
            }
            if info[.type] as? FileAttributeType == .typeDirectory {pattern += "/"}
            if existing.insert(pattern).inserted {pending.append(pattern)}
        }
        rules = pending
        trackedCount = paths.isEmpty ? 0 : try git(repo.root,["ls-files","-z","--"]+paths).split(separator:"\0").count
    }
    func apply()throws {
        guard !rules.isEmpty else {return}
        try repo.checkCurrentBranch()
        guard try Self.read(file) == original else {throw GitFailure(".gitignore 已被其他程序修改，请重新核对。")}
        var data = original ?? Data()
        let newline = data.range(of:Data([13,10])) == nil ? "\n":"\r\n"
        if !data.isEmpty && data.last != 10 {data.append(contentsOf:newline.utf8)}
        data.append(contentsOf:(rules.joined(separator:newline)+newline).utf8)
        try data.write(to:file,options:original == nil ? .withoutOverwriting:.atomic)
    }
}
