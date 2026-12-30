#!/bin/bash
# Builds the app and its packages into build/. Needs Xcode 26, and dpkg-deb for the packages.
#
#   scripts/build.sh sim     Simulator app:  build/out/NewTermKitty-sim.app
#   scripts/build.sh deb     Packages for jailbroken devices:  build/out/*.deb
#   scripts/build.sh         Both
#
# This calls xcodebuild with -target rather than -scheme, compiles the asset catalog by itself, and
# leaves the launch storyboard out. Schemes, actool and ibtool all refuse to work when the iOS
# platform that belongs to the Xcode version isn’t installed, although compiling doesn’t need it.
set -euo pipefail
cd "$(dirname "$0")/.."

root=$PWD
build=$root/build
out=$build/out
jobs=${JOBS:-4}
app=NewTermKitty
bundle_id=io.github.1pone.newterm-kitty
version=$(sed -n 's/^Version: //p' control)

mkdir -p "$out" "$build/logs" "$build/assets"

xcode() { # log name, arguments
	local log=$build/logs/$1.log
	shift
	if ! xcodebuild -project NewTerm.xcodeproj -clonedSourcePackagesDirPath "$build/spm" \
			"-IDECustomDerivedDataLocation=$build/dd" "$@" > "$log" 2>&1; then
		grep -E "error:" "$log" | cut -c1-300 | sort -u >&2 || true
		echo "Build failed, see $log" >&2
		return 1
	fi
}

patch_swiftterm() {
	# Makes images several times faster. See patches/README.md.
	local source=$build/spm/checkouts/SwiftTerm patch=$root/patches/SwiftTerm-1.99.6.patch
	if git -C "$source" apply --reverse --check "$patch" 2> /dev/null; then
		return # Already patched.
	fi
	chmod -R u+w "$source/Sources"
	git -C "$source" checkout -q -- Sources
	git -C "$source" apply "$patch"
}

compile() { # SDK, output app
	local products=$build/$1
	echo "Compiling for $1…"

	# With -target, Xcode builds this tool of SwiftTerm for iOS, but expects to find it here.
	mkdir -p "$products/Release"
	xcrun --sdk macosx swiftc -O -o "$products/Release/SwiftTermBuildInfoGenerator" \
		"$build"/spm/checkouts/SwiftTerm/Sources/SwiftTermBuildInfoGenerator/*.swift

	xcode "$1" -target "NewTerm (iOS)" -configuration Release -sdk "$1" -arch arm64 -jobs "$jobs" \
		-skipPackagePluginValidation -onlyUsePackageVersionsFromResolvedFile \
		SYMROOT="$products" OBJROOT="$products/obj" CODE_SIGNING_ALLOWED=NO \
		EXCLUDED_SOURCE_FILE_NAMES="Assets.xcassets LaunchScreen.storyboard" build

	rm -rf "$2"
	cp -R "$products/Release-$1/$app.app" "$2"
	cp "$build/assets/Assets.car" "$2/"
	add_icons "$2"
	add_launch_screen "$2/Info.plist"
}

compile_assets() {
	# For Catalyst, because actool wants a matching Simulator to do it for iOS. The images are the same.
	xcrun actool Resources/Assets.xcassets --compile "$build/assets" --platform macosx \
		--ui-framework-family uikit --target-device mac --minimum-deployment-target 12.0 \
		--app-icon AppIcon-Beta --output-partial-info-plist "$build/assets/partial.plist" \
		> "$build/logs/actool.log" 2>&1
}

add_icons() { # app
	local icon=Resources/Assets.xcassets/Brand/AppIcon-Beta.appiconset/IconBeta.png plist=$1/Info.plist
	local file size suffix
	for file in 60x60@2x:120 60x60@3x:180 76x76@2x~ipad:152 83.5x83.5@2x~ipad:167; do
		size=${file#*:}
		sips -s format png -z "$size" "$size" "$icon" --out "$1/AppIcon${file%:*}.png" > /dev/null
	done
	for suffix in "" "~ipad"; do
		plutil -insert "CFBundleIcons$suffix" -json \
			'{"CFBundlePrimaryIcon":{"CFBundleIconName":"AppIcon","CFBundleIconFiles":["AppIcon60x60"]}}' "$plist"
	done
	plutil -remove "CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName" "$plist"
	plutil -replace "CFBundleIcons~ipad.CFBundlePrimaryIcon" -json \
		'{"CFBundleIconFiles":["AppIcon60x60","AppIcon76x76","AppIcon83.5x83.5"]}' "$plist"
}

add_launch_screen() { # Info.plist
	local scenes=UIApplicationSceneManifest.UISceneConfigurations.UIWindowSceneSessionRoleApplication i
	plutil -remove UILaunchStoryboardName "$1"
	plutil -insert UILaunchScreen -json '{}' "$1"
	for i in 0 1 2; do
		plutil -remove "$scenes.$i.UILaunchStoryboardName" "$1"
	done
}

sign() { # app
	# Not ldid: old versions only write SHA-1 signatures, which current iOS rejects.
	codesign -f -s - -i "$bundle_id.loginhelper" --generate-entitlement-der \
		--entitlements App/entitlements.plist "$1/NewTermLoginHelper"
	codesign -f -s - -i "$bundle_id" --generate-entitlement-der \
		--entitlements App/entitlements.plist "$1"
}

package() { # name, dpkg architecture, install prefix
	local stage=$build/stage/$1 deb=$out/newterm-kitty_${version}_$1.deb script
	local bundle=$stage$3/Applications/$app.app
	rm -rf "$stage"
	mkdir -p "$stage/DEBIAN" "$stage$3/Applications"
	cp -R "$out/$app-ios.app" "$bundle"
	cp LICENSE.md "$bundle/"
	sign "$bundle"
	sed "s/^Architecture: .*/Architecture: $2/" control > "$stage/DEBIAN/control"
	for script in postinst prerm; do
		sed "s|@APP@|$3/Applications/$app.app|" "packaging/$script" > "$stage/DEBIAN/$script"
		chmod 755 "$stage/DEBIAN/$script"
	done
	dpkg-deb --root-owner-group -Zgzip -b "$stage" "$deb"
	rm -r "$stage"
}

build_sim() {
	compile iphonesimulator "$out/$app-sim.app"
	codesign -f -s - "$out/$app-sim.app/NewTermLoginHelper" "$out/$app-sim.app" 2> /dev/null
	echo "Built $out/$app-sim.app"
}

build_deb() {
	compile iphoneos "$out/$app-ios.app"
	xcrun strip -x "$out/$app-ios.app/$app" "$out/$app-ios.app/NewTermLoginHelper" 2> /dev/null
	# Dopamine: everything lives in /var/jb.
	package rootless iphoneos-arm64 /var/jb
	# RootHide (Relaxin): dpkg puts it into the jailbreak root, whose real path is random.
	package roothide iphoneos-arm64e ""
}

what=${1:-all}
case $what in
	sim|deb|all) ;;
	*) sed -n 's/^# \{0,1\}//p' "$0" | head -5 >&2; exit 1 ;;
esac

xcode packages -resolvePackageDependencies -onlyUsePackageVersionsFromResolvedFile
patch_swiftterm
compile_assets
if [[ $what != deb ]]; then build_sim; fi
if [[ $what != sim ]]; then build_deb; fi
