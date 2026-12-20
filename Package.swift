// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ZExp",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path:".deps/SwiftTerm")
    ],
    targets: [
        .executableTarget(name:"ZExp",dependencies:["SwiftTerm"],path:".",
            exclude:["docs","SwiftTermMac.txt","ZExp.app","Tests.swift","Icon.swift","Info.plist","build.sh","README.md","README.en.md"],
            sources:["main.swift","Compression.swift","CompressionUI.swift","Git.swift","Transfer.swift","GitUI.swift","GitIgnore.swift","Terminal.swift","Drag.swift","Changes.swift","Appearance.swift","Tabs.swift","ChangeTree.swift","FolderTree.swift","Commit.swift"])
    ]
)
