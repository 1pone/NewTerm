//
//  TerminalController.swift
//  NewTerm
//
//  Created by Adam Demasi on 10/1/18.
//  Copyright © 2018 HASHBANG Productions. All rights reserved.
//

import UIKit
import SwiftTerm
import os.log

@MainActor
public protocol TerminalControllerDelegate: AnyObject {
	func screenSizeDidChange(_ screenSize: ScreenSize)
	func activateBell()
	func titleDidChange(_ title: String?, isDirty: Bool, hasBell: Bool)
	func currentFileDidChange(_ url: URL?, inWorkingDirectory workingDirectoryURL: URL?)

	func saveFile(url: URL)
	func fileUploadRequested()

	func close()
	func didReceiveError(error: Error)
}

@MainActor
public class TerminalController {

	public weak var delegate: TerminalControllerDelegate?

	/// Shows the terminal, and also owns its state.
	public let view = TerminalScreenView()

	private var subProcess: SubProcess?
	private var subProcessFailureError: Error?

	private var processLaunchDate: Date?
	private var isTabVisible = true {
		didSet { view.notifyUpdateChanges = !isVisible }
	}
	private var isWindowVisible = true {
		didSet { view.notifyUpdateChanges = !isVisible }
	}
	private var isVisible: Bool { isTabVisible && isWindowVisible }
	private var isDirty = false {
		didSet { updateTitle() }
	}
	private var hasBell = false {
		didSet { updateTitle() }
	}

	public private(set) var screenSize: ScreenSize?

	private var lastBellDate: Date?

	internal var title: String?
	internal var userAndHostname: String?
	internal var user: String?
	internal var hostname: String?
	internal var isLocalhost: Bool { hostname == nil || hostname == ProcessInfo.processInfo.hostName }
	internal var currentWorkingDirectory: URL?

	internal var iTermIntegrationVersion: String?
	internal var shell: String?

	internal var logger = Logger(subsystem: "ws.hbang.Terminal", category: "TerminalController")

	private var colorMap: ColorMap?
	private var fontMetrics: FontMetrics?

	public init() {
		view.terminalDelegate = self

		NotificationCenter.default.addObserver(self, selector: #selector(self.preferencesUpdated), name: Preferences.didChangeNotification, object: nil)
		preferencesUpdated()

		NotificationCenter.default.addObserver(self, selector: #selector(self.appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(self.appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)

		UIDevice.current.isBatteryMonitoringEnabled = true
		NotificationCenter.default.addObserver(self, selector: #selector(self.powerStateChanged), name: UIDevice.batteryStateDidChangeNotification, object: nil)
		// This one can be posted on any thread.
		NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.powerStateChanged()
			}
		}
	}

	@objc private func preferencesUpdated() {
		let preferences = Preferences.shared
		if colorMap != preferences.colorMap {
			colorMap = preferences.colorMap
			view.apply(colorMap: preferences.colorMap)
		}
		if fontMetrics != preferences.fontMetrics {
			fontMetrics = preferences.fontMetrics
			view.apply(fontMetrics: preferences.fontMetrics)
		}
		powerStateChanged()
		updateScreenSize()
	}

	@objc private func powerStateChanged() {
		let preferences = Preferences.shared
		if ProcessInfo.processInfo.isLowPowerModeEnabled && preferences.reduceRefreshRateInLPM {
			view.apply(framesPerSecond: 15)
		} else {
			view.apply(framesPerSecond: UIDevice.current.batteryState == .unplugged
									? preferences.refreshRateOnBattery
									: preferences.refreshRateOnAC)
		}
	}

	public func windowDidEnterBackground() {
		isWindowVisible = false
	}

	public func windowWillEnterForeground() {
		isWindowVisible = true
	}

	@objc private func appWillResignActive() {
		isWindowVisible = false
	}

	@objc private func appDidBecomeActive() {
		isWindowVisible = true
	}

	public func terminalWillAppear() {
		isTabVisible = true
	}

	public func terminalWillDisappear() {
		isTabVisible = false
	}

	// MARK: - Sub Process

	public func startSubProcess() throws {
		let subProcess = SubProcess()
		self.subProcess = subProcess
		subProcess.delegate = self
		view.replyHandler = { [weak subProcess] data in
			subProcess?.write(data: [UTF8Char](data))
		}
		processLaunchDate = Date()
		do {
			try subProcess.start()
		} catch {
			subProcessFailureError = error
			throw error
		}
	}

	public func stopSubProcess() throws {
		defer { closeView() }
		try subProcess!.stop()
	}

	private func closeView() {
		// This is refused while the GPU is still busy with the last frame.
		if !view.updateUiClosed() {
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
				self.closeView()
			}
		}
	}

	// MARK: - Terminal

	public func write(_ data: [UTF8Char]) {
		subProcess?.write(data: data)
	}

	public func write(_ data: Data) {
		write([UTF8Char](data))
	}

	public func clearTerminal() {
		view.resetToInitialState()

		// To trigger a redraw, update the screen size, then update it back.
		if let screenSize = screenSize {
			var newScreenSize = screenSize
			newScreenSize.cols -= 1
			self.subProcess?.screenSize = newScreenSize

			DispatchQueue.main.async {
				self.subProcess?.screenSize = screenSize
			}
		}
	}

	/// Tells the process about the size of the terminal. The view works out the number of rows and
	/// columns by itself.
	private func updateScreenSize() {
		if view.bounds.isEmpty {
			// Not laid out yet.
			return
		}

		let dimensions = view.terminalDimensions
		let screenSize = ScreenSize(cols: UInt16(dimensions.cols),
																rows: UInt16(dimensions.rows),
																cellSize: view.cellPixelSize)
		if screenSize == self.screenSize {
			return
		}
		self.screenSize = screenSize
		subProcess?.screenSize = screenSize

		if let error = subProcessFailureError {
			let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
			view.feed(byteArray: [UTF8Char](ColorBars.render(screenSize: screenSize, message: message))[...])
		}

		delegate?.screenSizeDidChange(screenSize)
	}

	private func updateTitle() {
		var newTitle: String? = nil
		if let title = title,
			 !title.isEmpty {
			newTitle = title
		}
		if let hostname = hostname {
			let user = self.user == NSUserName() ? nil : self.user
			let cleanedHostname = hostname.replacingOccurrences(of: #"\.local$"#, with: "", options: .regularExpression, range: hostname.startIndex..<hostname.endIndex)
			let hostString: String
			if isLocalhost {
				hostString = user ?? ""
			} else {
				hostString = "\(user ?? "")\(user == nil ? "" : "@")\(cleanedHostname)"
			}
			if !hostString.isEmpty {
				newTitle = "[\(hostString)] \(newTitle ?? "")"
			}
		}
		self.delegate?.titleDidChange(newTitle,
																	isDirty: isDirty,
																	hasBell: hasBell)
	}

}

extension TerminalController: TerminalViewDelegate {

	public func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
		updateScreenSize()
	}

	public func send(source: TerminalView, data: ArraySlice<UInt8>) {
		write([UTF8Char](data))
	}

	public func bell(source: TerminalView) {
		// Throttle bell so it only rings a maximum of once a second.
		if lastBellDate == nil || lastBellDate! < Date(timeIntervalSinceNow: -1) {
			lastBellDate = Date()
			delegate?.activateBell()
		}

		if !isVisible && !hasBell {
			hasBell = true
		}
	}

	public func setTerminalTitle(source: TerminalView, title: String) {
		self.title = title
		updateTitle()
	}

	public func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
		currentWorkingDirectory = nil

		if let directory = directory,
			 let url = URL(string: directory),
			 url.isFileURL {
			hostname = url.host
			if isLocalhost {
				currentWorkingDirectory = url
			}
		}

		delegate?.currentFileDidChange(currentWorkingDirectory,
																	 inWorkingDirectory: currentWorkingDirectory)
	}

	public func rangeChanged(source: TerminalView, startY: Int, endY: Int) {
		if !isVisible && !isDirty {
			isDirty = true
		}
	}

	public func scrolled(source: TerminalView, position: Double) {}

}

extension TerminalController: TerminalInputProtocol {

	public var applicationCursor: Bool { view.terminalInputStateSnapshot()?.applicationCursor ?? false }

	public func receiveKeyboardInput(data: [UTF8Char]) {
		// This comes back to us in send(source:data:), after the view has scrolled down to the cursor.
		view.send(data: data[...])
	}

	public func paste(_ string: String) {
		view.pasteText(string)
	}

}

extension TerminalController: SubProcessDelegate {

	nonisolated func subProcessDidConnect() {
		// Yay
	}

	nonisolated func subProcess(didReceiveData data: ArraySlice<UTF8Char>) {
		// Parse the data right here, on the background thread. The view draws the result by itself.
		view.feed(byteArray: data)
	}

	nonisolated func subProcess(didDisconnectWithError error: Error?) {
		DispatchQueue.main.async {
			self.didDisconnect(error: error)
		}
	}

	private func didDisconnect(error: Error?) {
		if let error = error {
			delegate?.didReceiveError(error: error)
		} else {
			// This can be the user just typing an EOF (^D) to end the terminal session. However, it
			// can also happen because the process crashed for some reason. If it seems like the shell
			// exited gracefully, just close the tab.
			if (processLaunchDate ?? Date()) < Date(timeIntervalSinceNow: -3) {
				delegate?.close()
			}
		}

		// Write the termination message to the terminal.
		let processCompleted = String.localize("PROCESS_COMPLETED_TITLE", comment: "Title displayed when the terminal’s process has ended.")
		let cols = Int(subProcess?.screenSize.cols ?? 0)
		let messageLength = processCompleted.count + 2
		let divider = String(repeating: "═", count: max((cols - messageLength) / 2, 0))
		let message = "\r\n\u{1b}[0;31m\(divider) \u{1b}[1;31m\(processCompleted)\u{1b}[0;31m \(divider)\u{1b}[m\r\n"
		view.feed(text: message)
	}

	nonisolated func subProcess(didReceiveError error: Error) {
		DispatchQueue.main.async {
			self.delegate?.didReceiveError(error: error)
		}
	}

}
