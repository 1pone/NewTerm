//
//  JailbreakRoot.swift
//  NewTerm Common
//

import Foundation

/// Where the jailbreak keeps its files.
///
/// Rootless jailbreaks use the fixed path /var/jb. RootHide uses a folder with a random name, and its
/// command line tools (login among them) see that folder as /. NewTerm itself always sees real paths,
/// so paths need to be converted when they are passed between the two.
enum JailbreakRoot {

	/// Set on RootHide only.
	static let rootHide: String? = {
		// When a package is installed, each folder with an executable gets a link to the jailbreak root.
		#if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
		return nil
		#else
		let link = Bundle.main.bundlePath + "/.jbroot"
		if let root = canonicalPath(link) {
			return root
		}
		return rootHidePrefix(of: canonicalPath(Bundle.main.bundlePath) ?? Bundle.main.bundlePath)
		#endif
	}()

	/// Finds the root from the app’s own path, in case the link is missing.
	static func rootHidePrefix(of path: String) -> String? {
		let components = path.components(separatedBy: "/")
		guard let index = components.firstIndex(where: { $0.hasPrefix(".jbroot-") }) else {
			return nil
		}
		return components[...index].joined(separator: "/")
	}

	/// Converts a path as used by the shell to a real path.
	static func realPath(_ path: String) -> String {
		realPath(path, rootHide: rootHide, hasRootless: access("/var/jb/usr/bin", F_OK) == 0)
	}

	static func realPath(_ path: String, rootHide: String?, hasRootless: Bool) -> String {
		if let root = rootHide {
			if path == root || path.hasPrefix(root + "/") {
				return path
			}
			if path == "/rootfs" || path.hasPrefix("/rootfs/") {
				return path == "/rootfs" ? "/" : String(path.dropFirst("/rootfs".count))
			}
			return root + path
		}
		#if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
		return path
		#else
		return hasRootless && !path.hasPrefix("/var/jb/") ? "/var/jb" + path : path
		#endif
	}

	/// Converts a real path to the path that RootHide’s command line tools use.
	static func shellPath(_ path: String) -> String {
		guard let root = rootHide else {
			return path
		}
		return shellPath(canonicalPath(path) ?? path, rootHide: root)
	}

	static func shellPath(_ path: String, rootHide root: String) -> String {
		path.hasPrefix(root + "/") ? String(path.dropFirst(root.count)) : "/rootfs" + path
	}

	/// The jailbreak’s own entry for the current user, as real paths. The one of the system does not know
	/// which shell the user has picked.
	static let passwd: (home: String, shell: String)? = {
		#if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
		return nil
		#else
		guard let contents = try? String(contentsOfFile: realPath("/etc/passwd"), encoding: .utf8),
					let entry = passwdEntry(in: contents, uid: getuid()) else {
			return nil
		}
		// Rootless entries already are real paths: the home folder is outside of /var/jb.
		return rootHide == nil ? entry : (realPath(entry.home), realPath(entry.shell))
		#endif
	}()

	static func passwdEntry(in contents: String, uid: uid_t) -> (home: String, shell: String)? {
		for line in contents.components(separatedBy: "\n") where !line.hasPrefix("#") {
			let fields = line.components(separatedBy: ":")
			if fields.count == 7 && fields[2] == String(uid) && !fields[5].isEmpty && !fields[6].isEmpty {
				return (fields[5], fields[6])
			}
		}
		return nil
	}

	static let environment: [String] = rootHide == nil ? [] : [
		"PATH_LOCALE=\(realPath("/usr/share/locale"))"
	]

	private static func canonicalPath(_ path: String) -> String? {
		guard let result = realpath(path, nil) else {
			return nil
		}
		defer { free(result) }
		return String(cString: result)
	}

}
