//
//  AppRuntimeGuard.swift
//  Ksign
//
//  反调试 + 运行时完整性校验（Release）。
//  DEBUG 包全部跳过，方便 Xcode 调试。
//

import Foundation
import UIKit
import Darwin
import MachO
import Security

enum AppRuntimeGuard {
	private static var started = false
	private static var timer: DispatchSourceTimer?
	
	/// 尽早调用：deny-attach + 首检 + 周期巡检。
	static func start() {
		#if DEBUG
		return
		#else
		guard !started else { return }
		started = true
		
		denyDebuggerAttach()
		
		if !passesAllChecks() {
			terminate()
			return
		}
		
		startPeriodicScan()
		
		NotificationCenter.default.addObserver(
			forName: UIApplication.willEnterForegroundNotification,
			object: nil,
			queue: .main
		) { _ in
			evaluateOrDie()
		}
		NotificationCenter.default.addObserver(
			forName: UIApplication.didBecomeActiveNotification,
			object: nil,
			queue: .main
		) { _ in
			evaluateOrDie()
		}
		#endif
	}
	
	#if !DEBUG
	private static func evaluateOrDie() {
		denyDebuggerAttach()
		if !passesAllChecks() {
			terminate()
		}
	}
	
	private static func startPeriodicScan() {
		let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
		t.schedule(deadline: .now() + 2.5, repeating: 3.5, leeway: .milliseconds(400))
		t.setEventHandler {
			evaluateOrDie()
		}
		t.resume()
		timer = t
	}
	
	// MARK: - Anti-debug
	
	private static func denyDebuggerAttach() {
		#if arch(arm) || arch(arm64)
		let PT_DENY_ATTACH: Int32 = 31
		_ = ptrace(PT_DENY_ATTACH, 0, nil, 0)
		#endif
	}
	
	private static func isBeingDebugged() -> Bool {
		var info = kinfo_proc()
		var size = MemoryLayout<kinfo_proc>.stride
		var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
		let rc = sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
		guard rc == 0 else { return false }
		return (info.kp_proc.p_flag & P_TRACED) != 0
	}
	
	private static func hasSuspiciousParent() -> Bool {
		// 正常从 SpringBoard / launchd 拉起；调试器当父进程时常见 debugserver
		let ppid = getppid()
		guard ppid > 1 else { return false }
		var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, ppid]
		var size = MemoryLayout<kinfo_proc>.stride
		var info = kinfo_proc()
		guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return false }
		let parent = withUnsafeBytes(of: info.kp_proc.p_comm) { raw -> String in
			guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return "" }
			return String(cString: base).lowercased()
		}
		let bad = ["debugserver", "lldb", "gdb", "frida", "developer_disk"]
		return bad.contains { parent.contains($0) }
	}
	
	// MARK: - Integrity / injection
	
	private static func hasSuspiciousEnvironment() -> Bool {
		let keys = [
			"DYLD_INSERT_LIBRARIES",
			"DYLD_FORCE_FLAT_NAMESPACE",
			"DYLD_PRINT_LIBRARIES",
			"DYLD_PRINT_TO_FILE",
			"DYLD_SHARED_REGION",
		]
		for key in keys {
			if getenv(key) != nil { return true }
		}
		return false
	}
	
	private static func hasSuspiciousImages() -> Bool {
		let needles = [
			"frida", "frida-agent", "frida-gadget", "gadget.dylib",
			"cycript", "cynject",
			"substrate", "mobilesubstrate", "substitrate", "substitute",
			"libhooker", "ellekit",
			"sslkillswitch", "flex.dylib", "revealserver",
			"libsparkappstore", "tweakinject", "tweakloader",
			"cephei", "rocketbootstrap", "shadow.dylib", "choicy",
			"libobjc-trampolines-hook", "inject.dylib",
		]
		let count = _dyld_image_count()
		for i in 0..<count {
			guard let cName = _dyld_get_image_name(i) else { continue }
			let name = String(cString: cName).lowercased()
			if needles.contains(where: { name.contains($0) }) {
				return true
			}
		}
		return false
	}
	
	/// 完整性：能取到自身 SecCode，且主二进制仍带 Code Signature blob。
	/// （KYQ / 侧载重签后完整 SecCodeCheckValidity 常误杀，故不做过严 CMS 校验。）
	private static func isCodeSignatureIntact() -> Bool {
		var code: SecCode?
		guard SecCodeCopySelf([], &code) == errSecSuccess, code != nil else {
			return false
		}
		guard let exec = Bundle.main.executableURL else { return false }
		return machoHasCodeSignature(at: exec)
	}
	
	/// 粗检 Mach-O 是否仍含 LC_CODE_SIGNATURE（被掏空替换时常丢失）。
	private static func machoHasCodeSignature(at url: URL) -> Bool {
		guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
		defer { try? fh.close() }
		
		guard let magicData = try? fh.read(upToCount: 4), magicData.count == 4 else { return false }
		let magic = magicData.withUnsafeBytes { $0.load(as: UInt32.self) }
		
		let MH_MAGIC_64: UInt32 = 0xfeedfacf
		let MH_CIGAM_64: UInt32 = 0xcffaedfe
		let FAT_MAGIC: UInt32 = 0xcafebabe
		let FAT_CIGAM: UInt32 = 0xbebafeca
		let LC_CODE_SIGNATURE: UInt32 = 0x1d
		
		func scanSlice(start: UInt64) -> Bool {
			do {
				try fh.seek(toOffset: start)
				guard let hdr = try fh.read(upToCount: 32), hdr.count >= 28 else { return false }
				let ncmds: UInt32 = hdr.withUnsafeBytes { buf in
					// mach_header_64: magic(0) cputype(4) cpusubtype(8) filetype(12) ncmds(16)
					buf.load(fromByteOffset: 16, as: UInt32.self)
				}
				var offset = start + 32 // sizeof(mach_header_64)
				for _ in 0..<min(ncmds, 256) {
					try fh.seek(toOffset: offset)
					guard let cmdData = try fh.read(upToCount: 8), cmdData.count == 8 else { return false }
					let (cmd, cmdsize): (UInt32, UInt32) = cmdData.withUnsafeBytes { buf in
						(buf.load(fromByteOffset: 0, as: UInt32.self),
						 buf.load(fromByteOffset: 4, as: UInt32.self))
					}
					if cmd == LC_CODE_SIGNATURE { return true }
					guard cmdsize >= 8 else { return false }
					offset += UInt64(cmdsize)
				}
			} catch {
				return false
			}
			return false
		}
		
		if magic == MH_MAGIC_64 || magic == MH_CIGAM_64 {
			return scanSlice(start: 0)
		}
		if magic == FAT_MAGIC || magic == FAT_CIGAM {
			try? fh.seek(toOffset: 0)
			guard let fat = try? fh.read(upToCount: 8), fat.count == 8 else { return false }
			let nfat = fat.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self).bigEndian }
			guard nfat > 0 else { return false }
			try? fh.seek(toOffset: 8)
			guard let arch = try? fh.read(upToCount: 20), arch.count >= 12 else { return false }
			let offset = arch.withUnsafeBytes { $0.load(fromByteOffset: 8, as: UInt32.self).bigEndian }
			return scanSlice(start: UInt64(offset))
		}
		// 单架构 32-bit 极少见；放行以免误杀
		return true
	}
	
	/// 主包关键结构：可执行文件 + Info.plist 仍在。
	private static func isBundleStructureIntact() -> Bool {
		guard let exec = Bundle.main.executableURL else { return false }
		guard FileManager.default.fileExists(atPath: exec.path) else { return false }
		guard Bundle.main.bundleIdentifier?.isEmpty == false else { return false }
		guard Bundle.main.infoDictionary?["CFBundleShortVersionString"] != nil else { return false }
		
		// 被掏空 / 替换常见痕迹：可执行文件过小
		if let attrs = try? FileManager.default.attributesOfItem(atPath: exec.path),
		   let size = attrs[.size] as? NSNumber,
		   size.intValue < 64_000 {
			return false
		}
		return true
	}
	
	private static func passesAllChecks() -> Bool {
		if isBeingDebugged() { return false }
		if hasSuspiciousParent() { return false }
		if hasSuspiciousEnvironment() { return false }
		if hasSuspiciousImages() { return false }
		if !isBundleStructureIntact() { return false }
		if !isCodeSignatureIntact() { return false }
		return true
	}
	
	private static func terminate() {
		// 不弹窗、不打日志，降低逆向面
		DispatchQueue.main.async {
			exit(0)
		}
		// 若主队列已被卡住，硬退
		DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
			exit(0)
		}
	}
	#endif
}

#if !DEBUG
@_silgen_name("ptrace")
func ptrace(_ request: Int32, _ pid: Int32, _ addr: UnsafeRawPointer?, _ data: Int32) -> Int32
#endif
