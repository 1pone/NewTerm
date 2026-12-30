//
//  TerminalView.swift
//  NewTerm (iOS)
//
//  Created by Adam Demasi on 5/4/2022.
//

import SwiftUI
import NewTermCommon

/// Shows what a font and theme look like in the terminal.
struct TerminalSampleView: UIViewRepresentable {
	var fontMetrics = FontMetrics(font: AppFont(), fontSize: 12)
	var colorMap = ColorMap(theme: AppTheme())

	func makeUIView(context: Context) -> TerminalScreenView {
		let view = TerminalScreenView(scrollback: 100)
		view.isUserInteractionEnabled = false
		view.apply(fontMetrics: fontMetrics)
		view.apply(colorMap: colorMap)

		if let colorTest = try? Data(contentsOf: Bundle.main.url(forResource: "colortest", withExtension: "txt")!) {
			view.feed(byteArray: [UTF8Char](colorTest)[...])
		}
		return view
	}

	func updateUIView(_ view: TerminalScreenView, context: Context) {
		view.apply(fontMetrics: fontMetrics)
		view.apply(colorMap: colorMap)
	}

	static func dismantleUIView(_ view: TerminalScreenView, coordinator: ()) {
		view.updateUiClosed()
	}
}

struct TerminalSampleView_Previews: PreviewProvider {
	static var previews: some View {
		TerminalSampleView()
			.preferredColorScheme(.dark)
	}
}
