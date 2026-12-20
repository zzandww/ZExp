import AppKit

extension Explorer {
    func setupDrag(){
        grid.verticalMotionCanBeginDrag = true
        grid.registerForDraggedTypes([.fileURL])
        grid.setDraggingSourceOperationMask([.copy,.move],forLocal:true)
        grid.setDraggingSourceOperationMask([.copy,.move],forLocal:false)
    }
    func tableView(_ tableView:NSTableView,pasteboardWriterForRow index:Int)->NSPasteboardWriting? {
        guard !busy, visible.indices.contains(index) else {return nil}
        return visible[index].url as NSURL
    }
    func tableView(_ tableView:NSTableView,draggingSession session:NSDraggingSession,endedAt point:NSPoint,operation:NSDragOperation){
        if operation == .move && !busy {refresh()}
    }
    func dropFolder(_ index:Int)->URL {
        if visible.indices.contains(index),visible[index].folder {return visible[index].url}
        return current
    }
    func tableView(_ tableView:NSTableView,validateDrop info:NSDraggingInfo,proposedRow index:Int,proposedDropOperation op:NSTableView.DropOperation)->NSDragOperation {
        let position = grid.convert(info.draggingLocation,from:nil)
        let hover = grid.row(at:position)
        let target = dropFolder(hover)
        grid.setDropRow(target == current ? -1:hover,dropOperation:.on)
        return dropOperation(info,target)
    }
    func tableView(_ tableView:NSTableView,acceptDrop info:NSDraggingInfo,row index:Int,dropOperation op:NSTableView.DropOperation)->Bool {
        acceptFiles(info,dropFolder(index))
    }
    func dropOperation(_ info:NSDraggingInfo,_ target:URL)->NSDragOperation {
        guard !busy,info.draggingPasteboard.availableType(from:[.fileURL]) != nil else {return []}
        let allowed = info.draggingSourceOperationMask
        let local = (info.draggingSource as? NSTableView) === grid
        let flags = NSEvent.modifierFlags
        let move = allowed.contains(.move) && !flags.contains(.option) && (local || flags.contains(.command) || !allowed.contains(.copy))
        if local {
            if move && target.path == current.path {return []}
            if grid.selectedRowIndexes.contains(where:{visible.indices.contains($0) && visible[$0].url.path == target.path}) {return []}
        }
        return move ? .move : (allowed.contains(.copy) ? .copy:[])
    }
    func acceptFiles(_ info:NSDraggingInfo,_ target:URL)->Bool {
        let op = dropOperation(info,target)
        guard !op.isEmpty,let urls = info.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!urls.isEmpty else {return false}
        batch(urls){try transfer($0,to:target,move:op == .move)}
        return true
    }
}

final class FolderButton:Button {
    weak var owner:Explorer?
    let folder:URL
    init(_ owner:Explorer,_ folder:URL,_ symbol:String,_ name:String,_ action:@escaping ()->Void) {
        self.owner = owner
        self.folder = folder
        super.init(symbol,name,folder.path,action)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder:NSCoder){fatalError()}
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {draggingUpdated(sender)}
    override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation {
        let op = owner?.dropOperation(sender,folder) ?? []
        highlight(!op.isEmpty)
        return op
    }
    override func draggingExited(_ sender:NSDraggingInfo?){highlight(false)}
    override func draggingEnded(_ sender:NSDraggingInfo){highlight(false)}
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        highlight(false)
        return owner?.acceptFiles(sender,folder) ?? false
    }
}
