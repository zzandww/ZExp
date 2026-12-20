import AppKit

extension ChangesPanel {
    func compose(in stack:NSStackView){
        let card = NSStackView()
        card.orientation = .vertical
        card.spacing = 7
        func add(_ view:NSView,_ height:CGFloat){
            card.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo:card.widthAnchor).isActive = true
            view.heightAnchor.constraint(equalToConstant:height).isActive = true
        }
        let heading = label("提交说明",13)
        heading.font = .systemFont(ofSize:13,weight:.semibold)
        counter.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular)
        counter.toolTip = "建议标题不超过 72 个字符"
        add(row([heading,NSView(),counter]),18)
        subject.placeholderString = "简述这次修改"
        subject.font = .systemFont(ofSize:14,weight:.medium)
        subject.isBezeled = false;subject.drawsBackground = false
        subject.focusRingType = .none
        subject.delegate = self
        add(subject,22)
        add(line(),1)
        let bodyHeader = label("详细说明（可选）",11)
        bodyHeader.textColor = .secondaryLabelColor
        add(bodyHeader,15)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true;scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        details.isRichText = false;details.allowsUndo = true
        details.font = .systemFont(ofSize:13)
        details.textColor = .textColor
        details.drawsBackground = false
        details.isAutomaticQuoteSubstitutionEnabled = false
        details.isAutomaticDashSubstitutionEnabled = false
        details.autoresizingMask = .width
        details.textContainer?.widthTracksTextView = true
        details.textContainer?.lineFragmentPadding = 2
        scroll.documentView = details
        add(scroll,51)
        let panel = Theme.surround(card,color:.textBackgroundColor,amount:1,inset:14,vertical:11)
        stack.addArrangedSubview(panel)
        panel.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        let cancel = NSButton(title:"取消",target:self,action:#selector(cancelReview))
        cancel.keyEquivalent = "\u{1b}"
        send.target = self;send.action = #selector(submitReview)
        send.keyEquivalent = "\r";send.keyEquivalentModifierMask = .command
        send.bezelColor = .controlAccentColor
        send.toolTip = "提交到本地分支 (⌘↩)"
        notice.textColor = .secondaryLabelColor
        let actions = row([NSImageView(image:NSImage(systemSymbolName:"tray.full",accessibilityDescription:nil)!),notice,NSView(),cancel,send])
        stack.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo:stack.widthAnchor,constant:-8).isActive = true
        actions.heightAnchor.constraint(equalToConstant:32).isActive = true
        window.initialFirstResponder = subject
        updateReview()
    }
    func updateReview(){
        guard review else {return}
        let count = subject.stringValue.count
        counter.stringValue = "\(count) / 72"
        counter.textColor = count > 72 ? Theme.amber:.secondaryLabelColor
        if writing {
            notice.stringValue = submitting ? "正在创建本地提交…":"正在核对暂存区…"
        } else if hasConflicts {
            notice.stringValue = "请先解决文件冲突，再提交更改"
        } else {
            notice.stringValue = items.isEmpty ? "没有已暂存的文件":"提交全部 \(items.count) 个已暂存文件，仅保存在本地"
        }
        notice.textColor = hasConflicts ? Theme.amber:.secondaryLabelColor
        send.title = "提交到 "+String(repo.branch.prefix(36))
        send.isEnabled = !writing && !snapshot.isEmpty && !items.isEmpty && !subject.stringValue.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !hasConflicts
    }
    @objc func cancelReview(){window.performClose(nil)}
    @objc func submitReview(){
        guard send.isEnabled,!writing else {return}
        let title = subject.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let body = details.string.trimmingCharacters(in:.whitespacesAndNewlines)
        let message = title+(body.isEmpty ? "":"\n\n"+body)
        let r = repo, reviewed = snapshot
        writing = true;submitting = true
        subject.isEditable = false;details.isEditable = false
        updateReview()
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result {try r.commitReviewed(message,snapshot:reviewed)}
            DispatchQueue.main.async {
                self.writing = false;self.submitting = false
                switch result {
                case .success(let output):
                    self.committed = output
                    self.window.close()
                case .failure(let error):
                    self.subject.isEditable = true;self.details.isEditable = true
                    self.snapshot = ""
                    self.updateReview()
                    self.owner.warn(error.localizedDescription)
                    self.reload()
                }
            }
        }
    }
}
