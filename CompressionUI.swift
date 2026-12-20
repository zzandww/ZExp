import AppKit

extension Explorer {
    @objc func compressFiles(){changeCompression(restore:false)}
    @objc func restoreFiles(){changeCompression(restore:true)}
    func canChangeCompression(restore:Bool)->Bool {
        !busy && selected.contains{$0.folder || (!$0.package && ($0.compressedBytes != nil) == restore)}
    }
    private func changeCompression(restore:Bool) {
        guard canChangeCompression(restore:restore) else {return}
        let urls = selected.map{$0.url}
        let action = restore ? "还原透明压缩":"透明压缩"
        let alert = NSAlert()
        alert.messageText = action+" · "+(urls.count == 1 ? urls[0].lastPathComponent:"\(urls.count) 个项目")
        let explanation = restore
            ? "将压缩文件还原为普通存储，可能需要更多磁盘空间。"
            : "文件名和位置保持不变，仍可直接打开。只替换校验通过且能节省空间的文件，不生成压缩包。"
        alert.informativeText = explanation+"\n\n文件夹会递归处理，包含隐藏文件。跳过链接、应用包、.git 和未下载的云端文件。请先关闭正在编辑的文件。"
        alert.addButton(withTitle:restore ? "还原":"开始压缩")
        alert.addButton(withTitle:"取消")
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        performCompression(urls,restore:restore)
    }
    func performCompression(_ urls:[URL],restore:Bool) {
        guard !busy,!urls.isEmpty else {return}
        let progress = Progress(totalUnitCount:-1)
        compressionProgress = progress
        stopCompression.isHidden = false
        stopCompression.isEnabled = true
        busy = true
        let action = restore ? "正在还原":"正在压缩"
        progressText = action+"…"
        update()
        DispatchQueue.global(qos:.utility).async {
            let result = TransparentCompression.run(urls,restore:restore,progress:progress){ name in
                DispatchQueue.main.async {
                    guard self.compressionProgress === progress,!progress.isCancelled else {return}
                    self.progressText = action+"  "+name
                    self.status.stringValue = self.progressText
                }
            }
            DispatchQueue.main.async {
                self.compressionProgress = nil
                self.stopCompression.isHidden = true
                self.progressText = ""
                self.busy = false
                self.update()
                self.refresh()
                self.showCompressionReport(result,restore:restore,stopped:progress.isCancelled)
            }
        }
    }
    func cancelCompression(){
        compressionProgress?.cancel()
        stopCompression.isEnabled = false
        progressText = "正在停止，已完成的文件会保留…"
        update()
    }
    private func showCompressionReport(_ result:CompressionReport,restore:Bool,stopped:Bool) {
        func bytes(_ size:Int64)->String {ByteCountFormatter.string(fromByteCount:size,countStyle:.file)}
        let alert = NSAlert()
        let title = restore ? "还原":"压缩"
        alert.messageText = (stopped ? "已停止 · ":"")+"已"+title+" \(result.changed) 个文件"
        var lines = [String]()
        if result.changed > 0 {
            lines.append("磁盘占用    "+bytes(result.before)+"  →  "+bytes(result.after))
            if !restore {lines.append("节省空间    "+bytes(result.before-result.after))}
        }
        if result.skipped > 0 {lines.append("跳过 \(result.skipped) 项"+(restore ? "（未压缩或不适用）":"（无需压缩、不适用或没有节省空间）"))}
        if result.failed > 0 {
            alert.alertStyle = .warning
            lines.append("未完成 \(result.failed) 项")
            lines.append(contentsOf:result.errors)
        }
        if lines.isEmpty {lines.append("没有可处理的文件。")}
        alert.informativeText = lines.joined(separator:"\n")
        alert.addButton(withTitle:"完成")
        alert.runModal()
    }
}
