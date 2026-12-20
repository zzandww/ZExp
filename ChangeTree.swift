import Foundation

// A directory gets a different identity in the index and the worktree.
final class ChangeNode:NSObject {
    let relative:String
    let staged:Bool
    let change:Change?
    var children = [ChangeNode]()
    private var directories = [String:ChangeNode]()
    var count = 0
    var key:String {(staged ? "index/":"work/")+relative}
    var name:String {(relative as NSString).lastPathComponent}
    var group:Bool {relative.isEmpty}
    init(_ relative:String,_ staged:Bool,_ change:Change? = nil){
        self.relative = relative
        self.staged = staged
        self.change = change
    }
    func files()->[Change] {
        if let change {return [change]}
        return children.flatMap{$0.files()}
    }
    private func sortChildren(){
        children.sort {
            if ($0.change == nil) != ($1.change == nil) {return $0.change == nil}
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        for folder in directories.values {folder.sortChildren()}
    }
    static func make(_ changes:[Change],root:URL,tree:Bool,query:String)->[ChangeNode] {
        let groups = [ChangeNode("",true),ChangeNode("",false)]
        let prefix = root.path == "/" ? "/":root.path+"/"
        for file in changes where file.path.hasPrefix(prefix) {
            let path = String(file.path.dropFirst(prefix.count))
            guard query.isEmpty || path.localizedCaseInsensitiveContains(query) else {continue}
            var parent = groups[file.staged ? 0:1]
            parent.count += 1
            if tree {
                for part in path.split(separator:"/").dropLast() {
                    let folder = String(part)
                    if let existing = parent.directories[folder] {parent = existing}
                    else {
                        let child = ChangeNode(parent.group ? folder:parent.relative+"/"+folder,file.staged)
                        parent.directories[folder] = child
                        parent.children.append(child)
                        parent = child
                    }
                    parent.count += 1
                }
            }
            parent.children.append(ChangeNode(path,file.staged,file))
        }
        if tree {groups.forEach{$0.sortChildren()}}
        return groups.filter{$0.count > 0}
    }
}
