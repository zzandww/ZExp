import Foundation
func transfer(_ src:URL,to dir:URL,move:Bool)throws {
    let fm = FileManager.default
    let source = src.resolvingSymlinksInPath().standardizedFileURL.path
    let dest = dir.resolvingSymlinksInPath().standardizedFileURL.path
    guard source != "/",dest != source,!dest.hasPrefix(source+"/") else {throw CocoaError(.fileWriteInvalidFileName)}
    var target = dir.appendingPathComponent(src.lastPathComponent)
    if move {
        if src.deletingLastPathComponent().standardizedFileURL.path == dir.standardizedFileURL.path {return}
        try fm.moveItem(at:src,to:target)
    } else {
        var i = 1
        while fm.fileExists(atPath:target.path) {
            let name = src.deletingPathExtension().lastPathComponent+" - 副本"+(i == 1 ? "" : " (\(i))")
            target = dir.appendingPathComponent(name)
            if !src.pathExtension.isEmpty {target.appendPathExtension(src.pathExtension)}
            i += 1
        }
        try fm.copyItem(at:src,to:target)
    }
}

struct FolderSize {
    var bytes:Int64 = 0
    var partial = false

    static func calculate(_ dir:URL,cancelled:()->Bool)->FolderSize? {
        var result = FolderSize()
        let keys:Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]
        guard let walker = FileManager.default.enumerator(at:dir,includingPropertiesForKeys:Array(keys),options:[],errorHandler:{_,_ in
            result.partial = true
            return true
        }) else {return FolderSize(partial:true)}
        while !cancelled() {
            guard let item = walker.nextObject() as? URL else {return result}
            autoreleasepool {
                do {
                    let v = try item.resourceValues(forKeys:keys)
                    if v.isSymbolicLink == true {walker.skipDescendants();return}
                    if v.isRegularFile == true {
                        if let n = v.fileSize {result.bytes += Int64(n)} else {result.partial = true}
                    }
                } catch {result.partial = true}
            }
        }
        return nil
    }
}
