//
//  SubProcess.swift
//  NewTerm
//
//  Created by Adam Demasi on 9/1/18.
//  Copyright © 2018 HASHBANG Productions. All rights reserved.
//

import Foundation
import os.log

enum SubProcessIllegalStateError: Error, LocalizedError {
	case alreadyStarted, notStarted
	case openPtyFailed(errno: errno_t)
	case loginTtyFailed(errno: errno_t)
	case forkFailed(errno: errno_t)
	case deallocatedWhileRunning

	private func errorString(errno: errno_t) -> String {
		if let string = strerror(errno) {
			return String(cString: string)
		}
		return String(format: .localize("Unknown (%i)"), errno)
	}

	var errorDescription: String? {
		switch self {
		case .alreadyStarted, .notStarted, .deallocatedWhileRunning:
			return .localize("Internal state error")

		case .openPtyFailed(let errno):
			return String(format: .localize("Couldn’t initialize a terminal. %@"), errorString(errno: errno))

		case .loginTtyFailed(let errno):
			return String(format: .localize("Couldn’t prepare terminal for logging in. %@"), errorString(errno: errno))

		case .forkFailed(let errno):
			return String(format: .localize("Couldn’t start a terminal process. %@"), errorString(errno: errno))
		}
	}
}

enum SubProcessIOError: Error {
	case readFailed(errno: errno_t?)
	case writeFailed(errno: errno_t?)
}

protocol SubProcessDelegate: AnyObject {
	func subProcessDidConnect()
	/// Called on a background thread. Not returning yet slows down the process, which is wanted when it
	/// sends data faster than it can be handled.
	func subProcess(didReceiveData data: ArraySlice<UTF8Char>)
	func subProcess(didDisconnectWithError error: Error?)
	func subProcess(didReceiveError error: Error)
}

class SubProcess {

	private static let loginHelper: String = Bundle.main.path(forAuxiliaryExecutable: "NewTermLoginHelper")!

	private static let loginIsShell: Bool = {
		#if targetEnvironment(simulator)
		false
		#else
		// TODO: Temporary workaround for XinaA15
		(try? URL(fileURLWithPath: "/var/Liy/xina").checkResourceIsReachable()) == true
		#endif
	}()

	private static let login: String = {
		#if targetEnvironment(simulator)
		// There’s no login(1), but the helper is enough to get a working tty.
		// Installing apps to Simulator makes all but the main executable non-executable.
		chmod(loginHelper, 0o755)
		return loginHelper
		#elseif targetEnvironment(macCatalyst)
		return "/usr/bin/login"
		#else
		// TODO: Temporary workaround for XinaA15
		if loginIsShell {
			return "/var/jb/bin/zsh"
		}
		return [JailbreakRoot.realPath("/usr/bin/login"), "/usr/bin/login"]
			.first { (try? URL(fileURLWithPath: $0).checkResourceIsReachable()) == true } ?? "/usr/bin/login"
		#endif
	}()

	private static var loginArgv: [String] {
		#if targetEnvironment(simulator)
		return ["-NewTermLoginHelper"]
		#else
		// TODO: Temporary workaround for XinaA15
		if loginIsShell {
			return ["zsh", "--login", "-i"]
		}

		// Interestingly, despite what login(1) seems to imply, it still seems we need to manually
		// handle passing the -q (force hush login) flag. iTerm2 does this, so I guess it’s fine?
		let hushLoginURL = URL(fileURLWithPath: homeDirectory)/".hushlogin"
		let hushLogin = (try? hushLoginURL.checkResourceIsReachable()) == true
		return ["login", "-fp\(hushLogin ? "q" : "")", NSUserName(), JailbreakRoot.shellPath(loginHelper)]
		#endif
	}

	private static let baseEnvp: [String] = [
		"TERM=xterm-256color",
		"COLORTERM=truecolor",
		"TERM_PROGRAM=NewTerm",
		"LC_TERMINAL=NewTerm"
	]

	private static let userPasswd: (home: String, shell: String)? = {
		var buffer = [CChar](repeating: 0, count: max(sysconf(_SC_GETPW_R_SIZE_MAX), 4096))
		var pwd = passwd()
		var result: UnsafeMutablePointer<passwd>?
		guard ie_getpwuid_r(getuid(), &pwd, &buffer, buffer.count, &result) == 0, result != nil else {
			return nil
		}
		return (String(cString: pwd.pw_dir), String(cString: pwd.pw_shell))
	}()

	private static var shell: String {
		#if targetEnvironment(simulator)
		return "/bin/zsh"
		#else
		let candidates = [JailbreakRoot.passwd?.shell, userPasswd?.shell].compactMap { $0 }
			+ ["/usr/bin/zsh", "/usr/bin/bash", "/usr/bin/fish"].map(JailbreakRoot.realPath)
		return candidates.first { access($0, X_OK) == 0 } ?? "/bin/bash"
		#endif
	}

	private static var homeDirectory: String {
		if let home = JailbreakRoot.passwd?.home ?? userPasswd?.home {
			return home
		}
		return NSHomeDirectory()
	}

	weak var delegate: SubProcessDelegate?

	private var childPID: pid_t?
	private var fileDescriptor: Int32?

	/// Writing can block for as long as the process does not read, so it gets its own queue. The pty is
	/// closed on this queue too, so that it is never closed during a write.
	private let writeQueue = DispatchQueue(label: "ws.hbang.Terminal.write-queue", qos: .userInteractive)
	private let queue = DispatchQueue(label: "ws.hbang.Terminal.io-queue")
	private var reader: PTYReader?
	private var isStopping = false
	private var signalSource: DispatchSourceProcess?

	private let logger = Logger(subsystem: "ws.hbang.Terminal", category: "SubProcess")

	var screenSize = ScreenSize.default {
		didSet { updateWindowSize() }
	}

	func start(initialDirectory: String? = nil) throws {
		if childPID != nil {
			throw SubProcessIllegalStateError.alreadyStarted
		}

		// Initialise the pty
		var windowSize = screenSize.windowSize
		var fds = (primary: Int32(), replica: Int32())
		if openpty(&fds.primary, &fds.replica, nil, nil, &windowSize) != 0 {
			// Opening pty failed.
			let error = errno
			logger.error("openpty() failed: \(error, format: .darwinErrno)")
			throw SubProcessIllegalStateError.openPtyFailed(errno: error)
		}

		fileDescriptor = fds.primary
		_ = fcntl(fds.primary, F_SETFL, fcntl(fds.primary, F_GETFL) | O_NONBLOCK)
		// Without this, processes started for later tabs would keep this pty open.
		_ = fcntl(fds.primary, F_SETFD, FD_CLOEXEC)

		var actions: posix_spawn_file_actions_t!
		posix_spawn_file_actions_init(&actions)
		posix_spawn_file_actions_adddup2(&actions, fds.replica, STDIN_FILENO)
		posix_spawn_file_actions_adddup2(&actions, fds.replica, STDOUT_FILENO)
		posix_spawn_file_actions_adddup2(&actions, fds.replica, STDERR_FILENO)
		defer { posix_spawn_file_actions_destroy(&actions) }

		// TODO: At some point, come up with some way to keep track of working directory changes.
		// When opening a new tab, we can switch straight to the previous tab’s working directory.
		let argv: [UnsafeMutablePointer<CChar>?]
		if Self.loginIsShell {
			argv = Self.loginArgv.cStringArray
			chdir(initialDirectory ?? Self.homeDirectory)
		} else {
			argv = (Self.loginArgv + [initialDirectory ?? Self.homeDirectory, Self.shell]).cStringArray
		}
		let envp = (ProcessInfo.processInfo.environment.map { "\($0)=\($1)" } + Self.baseEnvp + [
			"LANG=\(localeCode)"
		] + JailbreakRoot.environment).cStringArray

		defer {
			argv.deallocate()
			envp.deallocate()
		}

		var pid = pid_t()
		let result = ie_posix_spawn(&pid, Self.login, &actions, nil, argv, envp)
		close(fds.replica)
		if result != 0 {
			// Fork failed.
			close(fds.primary)
			logger.error("posix_spawn() failed: \(result, format: .darwinErrno)")
			throw SubProcessIllegalStateError.forkFailed(errno: result)
		}

		logger.debug("Process forked: \(pid)")
		childPID = pid

		// Go ahead and plug a file handle into the child tty.
		let reader = PTYReader(fileDescriptor: fds.primary)
		self.reader = reader
		reader.start(onData: { [weak self] data in
			self?.delegate?.subProcess(didReceiveData: data)
		}, onEnd: { [weak self, writeQueue] in
			// This can happen if the user exits the terminal by typing `exit` or ^D, or if there’s a
			// catastrophic failure (e.g. /bin/login is broken).
			writeQueue.async {
				self?.fileDescriptor = nil
				close(fds.primary)
			}
			self?.queue.async {
				try? self?.stop()
			}
		})
		signalSource = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
		signalSource?.setEventHandler { [weak self] in
			// Usually the pty ends by itself once everything the process has written was read. It does not
			// if a background process still has it open.
			self?.queue.asyncAfter(deadline: .now() + 0.25) {
				try? self?.stop()
			}
		}

		signalSource?.activate()
		delegate!.subProcessDidConnect()
	}

	func stop(fromError: Bool = false) throws {
		guard let childPID = childPID else {
			throw SubProcessIllegalStateError.notStarted
		}

		// If process is still running, send it SIGKILL and wait for termination
		if kill(childPID, 0) == 0 {
			kill(childPID, SIGKILL)

			var status = Int32()
			waitpid(childPID, &status, WUNTRACED)

			logger.debug("Process stopped with exit code: \(WEXITSTATUS(status))")
		}

		self.childPID = nil
		// The descriptor is closed when the reader has finished with it.
		isStopping = true
		reader?.stop()
		reader = nil
		signalSource?.cancel()
		signalSource = nil

		if !fromError {
			// nil error means disconnected due to user request
			delegate?.subProcess(didDisconnectWithError: nil)
		}
	}

	func write(data: [UTF8Char]) {
		writeQueue.async {
			guard let fileDescriptor = self.fileDescriptor else {
				return
			}
			data.withUnsafeBytes { buffer in
				var offset = 0
				while offset < buffer.count && !self.isStopping {
					let count = Darwin.write(fileDescriptor, buffer.baseAddress! + offset, buffer.count - offset)
					if count > 0 {
						offset += count
					} else if count < 0 && errno == EAGAIN {
						// The process is not reading right now. Wait, but notice when it or this tab is gone.
						var poll = pollfd(fd: fileDescriptor, events: Int16(POLLOUT), revents: 0)
						_ = Darwin.poll(&poll, 1, 100)
						if poll.revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 {
							return
						}
					} else if !(count < 0 && errno == EINTR) {
						return
					}
				}
			}
		}
	}

	private var localeCode: String {
		// Try and find a locale suitable for the user. Use en_US.UTF-8 as fallback.
		// TODO: There has to be a better way to get a gettext locale out of the Apple locale. For
		// instance, a phone set to Simplified Chinese but a region of Australia will only have the
		// language zh_AU… which isn’t a thing. But gettext only has languages in country pairs, no
		// safe generic fallbacks exist, like zh-Hans in this case.
		var languages = Locale.preferredLanguages
		let preferredLocale = Preferences.shared.preferredLocale
		if preferredLocale != "",
			 Locale(identifier: preferredLocale).languageCode != nil {
			languages.insert(preferredLocale, at: 0)
		}

		for language in languages {
			let locale = Locale(identifier: language)
			if let languageCode = locale.languageCode,
				 let regionCode = locale.regionCode {
				let identifier = "\(languageCode)_\(regionCode).UTF-8"
				let url = URL(fileURLWithPath: JailbreakRoot.realPath("/usr/share/locale"))/identifier
				if (try? url.checkResourceIsReachable()) == true {
					return identifier
				}
			}
		}
		return "en_US.UTF-8"
	}

	private func updateWindowSize() {
		guard let fileDescriptor = fileDescriptor else {
			return
		}

		var windowSize = screenSize.windowSize
		if ioctl(fileDescriptor, TIOCSWINSZ, &windowSize) == -1 {
			let error = errno
			logger.error("Setting screen size failed: \(error, format: .darwinErrno)")
		}
	}

	deinit {
		if childPID != nil {
			logger.error("Illegal state - SubProcess deallocated while still running")
		}

		try? stop(fromError: true)
	}

}
