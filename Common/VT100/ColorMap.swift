//
//  ColorMap.swift
//  NewTerm Common
//
//  Created by Adam Demasi on 2/4/21.
//

import UIKit

public enum AnsiColorCode: Int, CaseIterable {
	case black, red, green, yellow, blue, purple, cyan, white
	case brightBlack, brightRed, brightGreen, brightYellow
	case brightBlue, brightPurple, brightCyan, brightWhite
}

public struct ColorMap: Hashable {

	public let background: UIColor
	public let foreground: UIColor
	public let foregroundBold: UIColor
	public let foregroundCursor: UIColor
	public let backgroundCursor: UIColor

	public let ansiColors: [AnsiColorCode: UIColor]

	public let isDark: Bool

	public var userInterfaceStyle: UIUserInterfaceStyle { isDark ? .dark : .light }

	public init(theme: AppTheme) {
		background = UIColor(propertyListValue: theme.background) ?? .systemGroupedBackground
		foreground = UIColor(propertyListValue: theme.text) ?? .systemGray6
		foregroundBold = UIColor(propertyListValue: theme.boldText) ?? .label
		foregroundCursor = UIColor(propertyListValue: theme.cursor) ?? .systemGreen
		backgroundCursor = foregroundCursor
		isDark = theme.isDark

		// TODO: For some reason .systemCyan doesn’t exist on macOS 12? Revisit this soon.
		var cyan: UIColor!
		if #available(iOS 15, *) {
			cyan = .systemCyan
		}
		if cyan == nil {
			cyan = UIColor(dynamicProvider: { _ in
				var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
				UIColor.systemBlue.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
				return UIColor(hue: h, saturation: s * 0.7, brightness: b * 1.3, alpha: a)
			})
		}

		var ansiColors: [AnsiColorCode: UIColor] = [
			.black:  .label,
			.red:    .systemRed,
			.green:  .systemGreen,
			.yellow: .systemYellow,
			.blue:   .systemBlue,
			.purple: .systemPurple,
			.cyan:   cyan,
			.white:  foreground,
			.brightBlack:  .label,
			.brightRed:    .systemRed,
			.brightGreen:  .systemGreen,
			.brightYellow: .systemYellow,
			.brightBlue:   .systemBlue,
			.brightPurple: .systemPurple,
			.brightCyan:   cyan,
			.brightWhite:  foregroundBold
		]

		if let colorTable = theme.colorTable,
			 colorTable.count == 16 {
			for (i, value) in colorTable.enumerated() {
				if let color = UIColor(propertyListValue: value) {
					ansiColors[.allCases[i]] = color
				}
			}
		}
		self.ansiColors = ansiColors
	}

}
