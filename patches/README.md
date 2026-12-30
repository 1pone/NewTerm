# Changes to SwiftTerm

`scripts/build.sh` applies `SwiftTerm-1.99.6.patch` to its copy of [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT license). The app also works without the patch, for example when it’s built from Xcode, but images are slower and the refresh rate setting has no effect.

- `KittyGraphics.swift`: uses the Adler-32 checksum of the system’s zlib, which is many times faster, and starts with a buffer of the right size when it inflates an image.
- `MetalTerminalRenderer.swift`: the loop that premultiplies and flips an image can be vectorized by the compiler. The result is the same. Also, when only images changed, it keeps the text that was already prepared for drawing, and reuses the buffers of the images.
- `Terminal.swift`: tells the view when the scrollback is erased, for example by `clear`. Otherwise it keeps its old size, and taps end up on the wrong row.
- `FrameDriver.swift`, `AppleTerminalView.swift`: adds `preferredFramesPerSecond`, which NewTerm’s refresh rate setting needs.
