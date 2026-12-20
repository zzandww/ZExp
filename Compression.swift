import Foundation
import Darwin

struct CompressionReport {
    var changed = 0, skipped = 0, failed = 0
    var before:Int64 = 0, after:Int64 = 0
    var errors = [String]()
    mutating func failure(_ url:URL,_ error:Error){
        failed += 1
        if errors.count < 5 {errors.append(url.lastPathComponent+" — "+error.localizedDescription)}
    }
}

private struct StorageError:LocalizedError {
    let errorDescription:String?
    init(_ reason:String){errorDescription = reason}
}

enum TransparentCompression {
    private static func info(_ url:URL)throws->stat {
        var value = stat()
        guard lstat(url.path,&value) == 0 else {throw posixError()}
        return value
    }
    static func allocatedIfCompressed(_ url:URL)->Int64? {
        guard let value = try? info(url),value.st_flags & UInt32(UF_COMPRESSED) != 0 else {return nil}
        return value.st_blocks * 512
    }
    private static func posixError()->NSError {
        NSError(domain:NSPOSIXErrorDomain,code:Int(errno))
    }
    static func run(_ urls:[URL],restore:Bool,progress:Progress = Progress(totalUnitCount:-1),
                    update:(String)->Void = {_ in}) -> CompressionReport {
        var report = CompressionReport()
        let fm = FileManager.default
        var lastUpdate = Date.distantPast
        func visit(_ url:URL,_ device:dev_t,walker:FileManager.DirectoryEnumerator? = nil) {
            do {
                let meta = try info(url)
                let type = meta.st_mode & S_IFMT
                if meta.st_dev != device || meta.st_flags & UInt32(SF_DATALESS) != 0 ||
                    url.lastPathComponent.lowercased() == ".git" || type == S_IFLNK {
                    walker?.skipDescendants()
                    report.skipped += 1
                    return
                }
                if type == S_IFDIR {
                    let v = try url.resourceValues(forKeys:[.isPackageKey,.isUbiquitousItemKey])
                    if v.isPackage == true || v.isUbiquitousItem == true {
                        walker?.skipDescendants()
                        report.skipped += 1
                    }
                    return
                }
                guard type == S_IFREG,meta.st_nlink == 1,meta.st_uid == geteuid(),
                      meta.st_mode & S_IWUSR != 0,meta.st_flags & ~(UInt32(UF_COMPRESSED) | UInt32(UF_HIDDEN)) == 0,
                      (meta.st_flags & UInt32(UF_COMPRESSED) != 0) == restore,
                      restore || meta.st_blocks > 8 else {report.skipped += 1;return}
                if Date().timeIntervalSince(lastUpdate) > 0.12 {
                    update(url.lastPathComponent)
                    lastUpdate = Date()
                }
                if let result = try process(url,meta,restore:restore,progress:progress) {
                    report.changed += 1
                    report.before += meta.st_blocks * 512
                    report.after += result.st_blocks * 512
                } else {report.skipped += 1}
            } catch {
                walker?.skipDescendants()
                report.failure(url,error)
            }
        }
        for root in urls {
            if progress.isCancelled {break}
            do {
                let meta = try info(root)
                let type = meta.st_mode & S_IFMT
                guard (type == S_IFDIR || type == S_IFREG),
                      !root.pathComponents.contains(where:{$0.lowercased() == ".git"}),
                      meta.st_flags & UInt32(SF_DATALESS) == 0 else {report.skipped += 1;continue}
                let values = try root.resourceValues(forKeys:[.volumeIsLocalKey,.isUbiquitousItemKey,.isPackageKey])
                guard values.isUbiquitousItem != true,values.isPackage != true else {report.skipped += 1;continue}
                var volume = statfs()
                guard statfs(root.path,&volume) == 0 else {throw posixError()}
                let format = withUnsafeBytes(of:&volume.f_fstypename){String(decoding:$0.prefix{$0 != 0},as:UTF8.self)}
                guard values.volumeIsLocal == true,["apfs","hfs"].contains(format) else {
                    throw StorageError("仅支持本地 APFS 或 HFS+ 卷。")
                }
                if type == S_IFREG {visit(root,meta.st_dev);continue}
                guard let walker = fm.enumerator(at:root,includingPropertiesForKeys:[.isPackageKey,.isUbiquitousItemKey],
                    options:[],errorHandler:{ url,error in
                        report.failure(url,error)
                        return !progress.isCancelled
                    }) else {throw StorageError("无法读取目录。")}
                while !progress.isCancelled,let url = walker.nextObject() as? URL {
                    autoreleasepool {visit(url,meta.st_dev,walker:walker)}
                }
            } catch {report.failure(root,error)}
        }
        return report
    }

    private static func sameFile(_ a:stat,_ b:stat)->Bool {
        a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_nlink == b.st_nlink &&
        a.st_size == b.st_size && a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec &&
        a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
    }
    private static func process(_ source:URL,_ original:stat,restore:Bool,progress:Progress)throws->stat? {
        guard !progress.isCancelled,
              try source.resourceValues(forKeys:[.isUbiquitousItemKey]).isUbiquitousItem != true else {return nil}
        let fm = FileManager.default
        let temp = try fm.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:source,create:true)
        let copy = temp.appendingPathComponent("candidate")
        var cleanup = true
        defer {if cleanup {try? fm.removeItem(at:temp)}}
        let ditto = Process(), diagnostics = Pipe()
        ditto.executableURL = URL(fileURLWithPath:"/usr/bin/ditto")
        let options = restore ? ["--nohfsCompression","--nopreserveHFSCompression"]:["--hfsCompression"]
        ditto.arguments = options+["--rsrc","--extattr","--acl","--nocache",source.path,copy.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = diagnostics
        ditto.standardInput = FileHandle.nullDevice
        try ditto.run()
        let message = diagnostics.fileHandleForReading.readDataToEndOfFile()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {throw StorageError(String(decoding:message.prefix(400),as:UTF8.self))}
        var result = try info(copy)
        guard !progress.isCancelled, (result.st_flags & UInt32(UF_COMPRESSED) != 0) != restore,
              restore || result.st_blocks < original.st_blocks else {return nil}
        // ditto may use the last modification date for creation on a new inode.
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = attrgroup_t(ATTR_CMN_CRTIME)
        var created = original.st_birthtimespec
        guard setattrlist(copy.path,&attributes,&created,MemoryLayout<timespec>.size,UInt32(FSOPT_NOFOLLOW)) == 0 else {throw posixError()}
        result = try info(copy)
        guard result.st_size == original.st_size, result.st_mode == original.st_mode,
              result.st_uid == original.st_uid, result.st_gid == original.st_gid,
              result.st_flags == original.st_flags ^ UInt32(UF_COMPRESSED),
              result.st_birthtimespec.tv_sec == created.tv_sec,result.st_birthtimespec.tv_nsec == created.tv_nsec,
              result.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec,
              result.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec,
              try metadataMatches(source,copy),fm.contentsEqual(atPath:source.path,andPath:copy.path) else {
            throw StorageError("副本未通过内容或属性校验，保留原文件。")
        }
        if progress.isCancelled {return nil}
        // Coordinate only the short replacement. Never overwrite a file changed during the copy.
        var coordinationError:NSError?,operationError:Error?
        var replaced = false
        NSFileCoordinator().coordinate(writingItemAt:source,options:.forReplacing,error:&coordinationError){ current in
            do {
                guard !progress.isCancelled else {return}
                let fd = open(current.path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_EXLOCK)
                guard fd >= 0 else {throw posixError()}
                defer {close(fd)}
                guard sameFile(try info(current),original),sameFile(try info(copy),result) else {
                    throw StorageError("文件已变化，已停止替换。")
                }
                guard renamex_np(copy.path,current.path,UInt32(RENAME_SWAP)) == 0 else {throw posixError()}
                // The original is now at copy. Never delete an unexpected file on a concurrent rename.
                cleanup = false
                guard let old = try? info(copy),old.st_ino == original.st_ino,old.st_dev == original.st_dev,
                      old.st_size == original.st_size,old.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec,
                      old.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec else {
                    if (try? info(current))?.st_ino == result.st_ino,
                       renamex_np(copy.path,current.path,UInt32(RENAME_SWAP)) == 0 {
                        cleanup = true
                        throw StorageError("文件发生变化，已恢复。")
                    }
                    throw StorageError("文件发生变化，请检查备份 "+copy.path)
                }
                cleanup = true
                replaced = true
            } catch {operationError = error}
        }
        if let error = operationError ?? coordinationError {throw error}
        return replaced ? result:nil
    }

    private static func metadataMatches(_ source:URL,_ copy:URL)throws->Bool {
        func permissions(_ path:String)throws->String {
            guard let acl = acl_get_file(path,ACL_TYPE_EXTENDED) else {
                if errno == ENOENT {return ""}
                throw posixError()
            }
            defer {acl_free(UnsafeMutableRawPointer(acl))}
            guard let text = acl_to_text(acl,nil) else {throw posixError()}
            defer {acl_free(text)}
            return String(cString:text)
        }
        guard try permissions(source.path) == permissions(copy.path) else {return false}
        let count = listxattr(source.path,nil,0,XATTR_NOFOLLOW)
        guard count >= 0 else {throw posixError()}
        if count == 0 {return true}
        var names = [CChar](repeating:0,count:count)
        guard listxattr(source.path,&names,count,XATTR_NOFOLLOW) == count else {return false}
        for name in names.split(separator:0) {
            let key = Array(name)+[0]
            let size = getxattr(source.path,key,nil,0,0,XATTR_NOFOLLOW)
            guard size >= 0,size <= 1_048_576,getxattr(copy.path,key,nil,0,0,XATTR_NOFOLLOW) == size else {return false}
            var left = [UInt8](repeating:0,count:size),right = left
            guard getxattr(source.path,key,&left,size,0,XATTR_NOFOLLOW) == size,
                  getxattr(copy.path,key,&right,size,0,XATTR_NOFOLLOW) == size,left == right else {return false}
        }
        return true
    }
}
