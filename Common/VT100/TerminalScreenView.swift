//
//  TerminalScreenView.swift
//  NewTerm Common
//

import UIKit
import SwiftTerm
import os.log

/// SwiftTerm’s terminal view, set up to only draw the terminal and to handle touches on it.
///
/// The keyboard stays with another view (see `inputResponder`), which brings NewTerm’s own toolbars.
public class TerminalScreenView: SwiftTerm.TerminalView {

	/// The view that receives keyboard input on behalf of this one. It has to be a superview.
	public weak var inputResponder: UIView?

	/// Called with replies from the terminal to the program, such as the cursor position. This happens on
	/// the thread that parses the output. Programs like to wait for replies, so don’t make them wait for
	/// the main thread. Set this before any output is processed.
	nonisolated(unsafe) var replyHandler: ((ArraySlice<UInt8>) -> Void)?

	public init(scrollback: Int = 10_000) {
		let options = TerminalOptions(termName: "xterm-256color",
																	cursorStyle: .steadyBlock,
																	scrollback: scrollback,
																	kittyGraphics: Self.kittyGraphics)
		super.init(frame: .zero, options: options)

		inputAccessoryView = nil
		contentInsetAdjustmentBehavior = .never
		caretViewTracksFocus = false
		linkReporting = .none
		linkHighlightMode = .hoverWithModifier
		touchLinkActivation = .none
	}

	public required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	/// Animations send each full-screen frame as a new image before they delete the previous one, so
	/// there have to be at least two. Leave the same amount again for images that aren’t in use right now.
	private static var kittyGraphics: KittyGraphicsConfiguration {
		let screen = UIScreen.main.nativeBounds.size
		let bytes = Int(screen.width * screen.height) * 4 * 4
		return KittyGraphicsConfiguration(storageLimitBytesPerScreen: UInt32(max(bytes, 64 * 1024 * 1024)),
																			localMediaPolicy: .sharedMemory)
	}

	/// The size of a character in pixels.
	public var cellPixelSize: CGSize {
		let dimensions = terminalDimensions
		let size = getOptimalFrameSize().size
		let scale = UIScreen.main.scale
		return CGSize(width: (size.width / CGFloat(dimensions.cols) * scale).rounded(),
									height: (size.height / CGFloat(dimensions.rows) * scale).rounded())
	}

	// MARK: - Appearance

	public func apply(fontMetrics: FontMetrics) {
		setFonts(normal: fontMetrics.regularFont,
						 bold: fontMetrics.boldFont,
						 italic: fontMetrics.italicFont,
						 boldItalic: fontMetrics.boldItalicFont)
	}

	public func apply(colorMap: ColorMap) {
		// Some colors depend on dark mode, and SwiftTerm needs to know their final value.
		let traits = UITraitCollection(userInterfaceStyle: colorMap.userInterfaceStyle)
		let resolve = { (color: UIColor) in color.resolvedColor(with: traits) }

		installColors(AnsiColorCode.allCases.map { SwiftTerm.Color(uiColor: resolve(colorMap.ansiColors[$0]!)) })
		nativeForegroundColor = resolve(colorMap.foreground)
		nativeBackgroundColor = resolve(colorMap.background)
		caretColor = resolve(colorMap.backgroundCursor)
		caretTextColor = resolve(colorMap.background)
		indicatorStyle = colorMap.isDark ? .white : .black
	}

	/// SwiftTerm draws as often as the display can. The limit is part of our patch, which is missing when
	/// the app is built without scripts/build.sh.
	func apply(framesPerSecond: Int) {
		if responds(to: NSSelectorFromString("setPreferredFramesPerSecond:")) {
			setValue(framesPerSecond, forKey: "preferredFramesPerSecond")
		}
	}

	public override func didMoveToWindow() {
		super.didMoveToWindow()

		if window != nil && !isUsingMetalRenderer {
			do {
				try setUseMetal(true)
			} catch {
				// Not a problem, just slower.
				Logger().error("Metal renderer is not available: \(String(describing: error))")
			}
		}
	}

	// MARK: - Terminal

	nonisolated public override func send(source: Terminal, data: ArraySlice<UInt8>) {
		replyHandler?(data)
	}

	// MARK: - UIResponder

	public override var canBecomeFirstResponder: Bool { false }

	public override var isFirstResponder: Bool { inputResponder?.isFirstResponder ?? false }

	@discardableResult
	public override func becomeFirstResponder() -> Bool {
		inputResponder?.becomeFirstResponder() ?? false
	}

}

fileprivate extension SwiftTerm.Color {
	convenience init(uiColor color: UIColor) {
		var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
		color.getRed(&red, green: &green, blue: &blue, alpha: nil)
		let value = { (component: CGFloat) in UInt16(max(0, min(1, component)) * 65535) }
		self.init(red: value(red), green: value(green), blue: value(blue))
	}
}
