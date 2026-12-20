#!/bin/zsh
set -eu
cd "${0:A:h}"
app=ZExp.app/Contents
mkdir -p "$app"/{MacOS,Resources} .deps
dep=.deps/SwiftTerm
if [[ ! -d "$dep/Sources" ]]; then
    git clone --depth 1 --branch v1.99.6 https://github.com/migueldeicaza/SwiftTerm.git "$dep"
    [[ "$(git -C "$dep" rev-parse HEAD)" = 2ac12e98beadedc67cd56e622285a38f369075b8 ]]
fi
cp SwiftTermMac.txt "$dep/Package.swift"
swift build -c release --scratch-path .build/mac -j 6 --product ZExp
cp "$dep/LICENSE" "$app/Resources/SwiftTerm-LICENSE.txt"
cp Info.plist "$app/"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swift Icon.swift "$tmp"
iconutil -c icns "$tmp/ZExp.iconset" -o "$app/Resources/ZExp.icns"
cp .build/mac/release/ZExp "$app/MacOS/ZExp.new"
mv -f "$app/MacOS/ZExp.new" "$app/MacOS/ZExp"
codesign --force --sign - ZExp.app
codesign --verify ZExp.app
