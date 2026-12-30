# NewTerm Kitty

An unofficial fork of the [NewTerm 3](https://github.com/hbang/NewTerm) beta by HASHBANG Productions that can show images with the [Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/). It has its own bundle and package identifier (`io.github.1pone.newterm-kitty`), so it can be installed next to the official app. Please report problems with it to this fork, not to HASHBANG Productions.

Changes from NewTerm 3.0 beta 1:

- The terminal is drawn by the UIKit/Metal view of [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 1.99.6, with a [small patch](patches/README.md), instead of a list of SwiftUI views.
- Output is read and parsed on threads of its own, and replies to the program don’t wait for the user interface.
- Programs can find out the size of the terminal in pixels.
- Packages for rootless (Dopamine) and RootHide (Relaxin) jailbreaks. Requires iOS 15.
- Changes to the font, theme and refresh rate apply to open terminals. Closing a tab ends its processes.

It has been tested in the iPad simulator only, not yet on a real device.

<p align="center">
<img src="assets/kitty-staveflow.png" width="500" alt="Staveflow drawing a piano score as images in NewTerm Kitty">
<br>
<em><a href="https://github.com/1pone/staveflow">Staveflow</a> playing a score, drawn with Kitty graphics</em>
</p>

### Install

Download the .deb for your jailbreak from [Releases](https://github.com/1pone/NewTerm/releases), or [build it](#building). `dpkg --print-architecture` tells you which one you need. Then install it with `sudo dpkg -i <file>`.

| Architecture | Jailbreak | File |
|---|---|---|
| `iphoneos-arm64` | Rootless, such as Dopamine | `newterm-kitty_…_rootless.deb` |
| `iphoneos-arm64e` | RootHide, such as Relaxin | `newterm-kitty_…_roothide.deb` |

### 中文说明

这是 [NewTerm 3](https://github.com/hbang/NewTerm) 测试版的非官方分支，增加了 Kitty 图片协议，终端里的程序可以直接显示图片。它可以和官方版同时安装，需要 iOS 15 或更高版本。目前只在 iPad 模拟器里测试过，还没有在真机上测试。

安装：在 [Releases](https://github.com/1pone/NewTerm/releases) 下载对应的 .deb，然后运行 `sudo dpkg -i <文件>`。`dpkg --print-architecture` 显示 `iphoneos-arm64` 的用 `rootless`（无根，例如 Dopamine），显示 `iphoneos-arm64e` 的用 `roothide`（隐根，例如 Relaxin）。

使用中的问题请反馈到本分支，不要打扰官方作者。

---

The original README follows.

---

# ![NewTerm](https://github.com/hbang/NewTerm/raw/main/assets/banner.jpg)

<p align="center">
	<strong><a href="https://chariz.com/get/newterm-beta">Download NewTerm 3 (Beta) on Chariz</a></strong>
	<br>
	or
	<br>
	<strong><a href="https://chariz.com/get/newterm">Download NewTerm 2 (Stable) on Chariz</a></strong>
</p>

---

Introducing **NewTerm 3**, a significant rewrite of the popular NewTerm 2 terminal emulator app for iOS.

NewTerm 3 delivers improved performance and more accurate emulation. The user interface has been rebuilt, making it easier to use and more visually appealing. Supporting iOS 14 and newer, NewTerm 3 aims to be the best terminal emulator available for iOS. Whether you’re an advanced user looking to get some work done on the command line of your iOS device, or just want to try out some new commands and scripts, NewTerm 3 has you covered.

One of the key features of NewTerm 3 is its support for [iTerm2 Shell Integration](https://chariz.com/get/iterm2-shell-integration). This brings tighter integration between the terminal app and the programs you use. For instance, NewTerm is aware of the current working directory of each terminal, so when you open a new tab, it’s already running in that same directory. You can also directly upload and download files within an SSH session using the `it2ul` and `it2dl` commands.

Another standout feature of NewTerm 3 is its ability to create split-screen panes on iPads. This allows you to run multiple terminal sessions simultaneously, making it easier to multitask and work with multiple command-line tools simultaneously. You can have unlimited panes and resize them to fit whatever task you need.

Performance is a top concern when it comes to terminal emulation. NewTerm 3 is designed to achieve 120 frames-per-second performance on iPhones and iPads with ProMotion, making for a smooth and responsive experience. However, if you’re concerned about battery life, you can tune the performance down to 60, 30, or 15 fps. NewTerm is aware of Low Power Mode, and by default, automatically reduces performance to 15 fps when it’s enabled.

NewTerm 3 also includes a host of other enhancements designed to make it the best terminal app available for iOS. Whether you’re a seasoned command-line user or just getting started, NewTerm 3 has something to offer everyone.

NewTerm 3 is a work in progress, and is not yet considered stable. While we’ve made every effort to ensure its quality, please be aware that there may still be some bugs or unfinished features. If you’re not comfortable using beta software, we recommend using [NewTerm 2](https://chariz.com/get/newterm) until NewTerm 3 is ready for release.

This is only an early preview of what we’ve got planned for NewTerm. Stay tuned for further updates!

## Building
The Xcode project builds with the latest release of Xcode, once Swift Package Manager dependencies have been downloaded.

The most convenient way to test the app is by building for the “My Mac” target. For debugging iOS-specific functionality, a mostly-functional terminal does work in the Simulator. It will spawn with a weird prompt that says “I have no name!”, as Simulator seems to block access to macOS’s Open Directory user database. However, you should still be able to do everything your logged-in macOS user can do.

To build it from the command line, run `scripts/build.sh`. It needs Xcode 26, and `dpkg-deb` for the packages. No Simulator or device has to be set up.

- `scripts/build.sh sim` builds `build/out/NewTermKitty-sim.app`. Install it with `xcrun simctl install booted build/out/NewTermKitty-sim.app`.
- `scripts/build.sh deb` builds two packages in `build/out`: `…_rootless.deb` for Dopamine, and `…_roothide.deb` for RootHide. Install the right one with your package manager, or with `sudo dpkg -i`.

## License
Licensed under the Apache License, version 2.0. Refer to [LICENSE.md](LICENSE.md).
