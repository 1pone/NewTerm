//
//  PTYReader.swift
//  NewTerm Common
//

import Foundation

/// Drains a pty on one thread and hands the bytes over on a second one.
///
/// Darwin ptys only hold about 1 KB, so a program sending an image is blocked again after each read.
/// Reading must therefore go on while the previous batch is being parsed. The ring of buffers is
/// bounded: when parsing falls behind, reading stops, and the program waits in write().
final class PTYReader {

	private final class Buffer {
		var bytes = [UInt8](repeating: 0, count: 65536)
		/// 0 marks the end of the stream.
		var count = 0
	}

	/// A smaller batch is most likely an interactive reply. Pass it on without waiting for more.
	private static let streamingThreshold = 1024
	/// How long to wait for a streaming program to refill the pty before passing on a partial batch.
	private static let refillWait: UInt64 = 50_000

	private let fileDescriptor: Int32
	private var wakePipe: [Int32] = [-1, -1]

	private let buffers = (0..<4).map { _ in Buffer() }
	private let free = DispatchSemaphore(value: 0)
	private let filled = DispatchSemaphore(value: 0)

	/// The file descriptor must be non-blocking. The reader never closes it. `onEnd` is called on the
	/// parsing thread, once nothing uses the descriptor any more.
	init(fileDescriptor: Int32) {
		self.fileDescriptor = fileDescriptor
		pipe(&wakePipe)

		// Not the initial value of the semaphore: it must not be lower than that when it’s deallocated.
		buffers.forEach { _ in free.signal() }
	}

	deinit {
		wakePipe.forEach { close($0) }
	}

	func start(onData: @escaping (ArraySlice<UInt8>) -> Void, onEnd: @escaping () -> Void) {
		startThread(name: "ws.hbang.Terminal.pty-read") {
			self.readLoop()
		}
		startThread(name: "ws.hbang.Terminal.pty-parse") {
			var index = 0
			while true {
				self.filled.wait()
				let buffer = self.buffers[index]
				if buffer.count == 0 {
					break
				}
				autoreleasepool {
					onData(buffer.bytes[0..<buffer.count])
				}
				index = (index + 1) % self.buffers.count
				self.free.signal()
			}
			onEnd()
		}
	}

	/// Ends the stream. Can be called from any thread, more than once.
	func stop() {
		var byte: UInt8 = 0
		_ = write(wakePipe[1], &byte, 1)
	}

	private func startThread(name: String, block: @escaping () -> Void) {
		let thread = Thread(block: block)
		thread.name = name
		thread.qualityOfService = .userInteractive
		thread.start()
	}

	private func readLoop() {
		var index = 0
		while true {
			free.wait()
			let buffer = buffers[index]
			buffer.count = fill(&buffer.bytes)
			filled.signal()
			if buffer.count == 0 {
				return
			}
			index = (index + 1) % buffers.count
		}
	}

	/// Returns the number of bytes read, or 0 at the end of the stream.
	private func fill(_ bytes: inout [UInt8]) -> Int {
		if !waitUntilReadable() {
			return 0
		}
		return bytes.withUnsafeMutableBytes { target in
			var total = 0
			var waitingSince: UInt64?
			while total < target.count {
				let count = read(fileDescriptor, target.baseAddress! + total, target.count - total)
				if count > 0 {
					total += count
					waitingSince = nil
					continue
				}
				if count < 0 && errno == EINTR {
					continue
				}
				guard count < 0 && errno == EAGAIN else {
					// End of file, or the other side is gone (EIO). If there is data left to pass on, the next
					// read reports the end again.
					return total
				}

				if total == 0 {
					if !waitUntilReadable() {
						return 0
					}
				} else if total < Self.streamingThreshold {
					return total
				} else {
					let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
					if now - (waitingSince ?? now) > Self.refillWait {
						return total
					}
					waitingSince = waitingSince ?? now
					// Spin for a microsecond before trying again. Don’t yield: when the system is busy, it can
					// take many milliseconds until it’s our turn again, while the program is stuck in write().
					while clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - now < 1000 {}
				}
			}
			return total
		}
	}

	/// Returns false when the reader was stopped.
	private func waitUntilReadable() -> Bool {
		var polls = [
			pollfd(fd: fileDescriptor, events: Int16(POLLIN), revents: 0),
			pollfd(fd: wakePipe[0], events: Int16(POLLIN), revents: 0)
		]
		while poll(&polls, 2, -1) < 0 && errno == EINTR {}
		return polls[1].revents == 0
	}

}
