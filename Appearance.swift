import AppKit

enum Theme {
    static func color(_ light:Int,_ dark:Int)->NSColor {
        NSColor(name:nil){appearance in
            let value = appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark:light
            return NSColor(srgbRed:CGFloat(value>>16)/255,green:CGFloat((value>>8)&255)/255,blue:CGFloat(value&255)/255,alpha:1)
        }
    }
    static let tab = color(0xFFFFFF,0x474749)
    static let panel = color(0xFFFFFF,0x303032)
    static let glassBase = color(0xFCFCFD,0x232325)
    static let green = color(0x227543,0x79D895)
    static let amber = color(0x935516,0xF5BF77)
    static let blue = color(0x316498,0x8EC5FC)
    static let red = color(0xB4313B,0xFC9596)
    // Resolve semantic colors using the specific view, including app-only appearance overrides.
    static func sidebar(_ content:NSView)->NSView {
        surround(content,color:color(0xF3F3F5,0x2B2B2D),amount:1)
    }
    static func backdrop(_ window:NSWindow) {
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.isMovable = true
        window.styleMask.remove(.fullSizeContentView)
    }
    static func surround(_ content:NSView,color:NSColor,amount:CGFloat,radius:CGFloat = 10,inset:CGFloat = 0,vertical:CGFloat = 0,glass:Bool = false)->NSView {
        let surface = Surface(color:color,amount:amount,radius:radius)
        fill(content,surface,inset,vertical)
        if #available(macOS 26,*),glass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let lens = NSGlassEffectView()
            lens.cornerRadius = radius
            lens.style = .regular
            lens.contentView = surface
            return lens
        }
        return surface
    }
}
final class Surface:NSView {
    let color:NSColor
    let amount:CGFloat
    init(color:NSColor,amount:CGFloat,radius:CGFloat){
        self.amount = amount
        self.color = color
        super.init(frame:.zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        updateLayer()
    }
    override var wantsUpdateLayer:Bool {true}
    override func updateLayer(){
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = color.withAlphaComponent(amount).cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();needsDisplay = true}
    required init?(coder:NSCoder){fatalError()}
}
final class ChangeBadge:NSTextField {
    init(_ text:String,color:NSColor) {
        super.init(frame:.zero)
        isEditable = false;isSelectable = false;isBordered = false
        drawsBackground = false
        alignment = .center
        font = .systemFont(ofSize:11,weight:.medium)
        textColor = color
        stringValue = " "+text+" "
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.backgroundColor = color.withAlphaComponent(0.095).cgColor
        setContentCompressionResistancePriority(.required,for:.horizontal)
    }
    override func viewDidChangeEffectiveAppearance(){
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = textColor?.withAlphaComponent(0.11).cgColor
        }
    }
    required init?(coder:NSCoder){fatalError()}
}

extension Explorer {
    @objc func changeAppearance(_ sender:NSMenuItem){
        UserDefaults.standard.set(sender.tag,forKey:"appearanceMode")
        applyAppearance()
    }
    func applyAppearance(){
        switch UserDefaults.standard.integer(forKey:"appearanceMode"){
        case 1:NSApp.appearance = NSAppearance(named:.aqua)
        case 2:NSApp.appearance = NSAppearance(named:.darkAqua)
        default:NSApp.appearance = nil
        }
    }
}
