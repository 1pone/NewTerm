//
//  TerminalInputProtocol.swift
//  NewTerm Common
//
//  Created by Adam Demasi on 20/6/19.
//

import Foundation

@MainActor
public protocol TerminalInputProtocol: AnyObject {

	func receiveKeyboardInput(data: [UTF8Char])
	func paste(_ string: String)

	var applicationCursor: Bool { get }

}
