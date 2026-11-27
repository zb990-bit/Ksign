//
//  AppRuntimeGuard.swift
//  Ksign
//
//  反调试 + 运行时完整性校验（Release）。
//  DEBUG 包全部跳过，方便 Xcode 调试。
//
//  注意：本 App 常在越狱 / TrollStore 环境运行，系统级 Substrate/ElleKit
//  注入不能当攻击处理，否则会安装后秒退。
//

import Foundation
import UIKit
import Darwin
import MachO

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
		t.schedule(deadline: .now() + 3.0, repeating: 5.0, leeway: .milliseconds(500))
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
		// 仅调试器；不要把 SpringBoard / launchd / TrollStore 等算进去
		let bad = ["debugserver", "lldb", "gdb", "developer_disk"]
		return bad.contains { parent.contains($0) }
	}
	
	// MARK: - Integrity / injection
	
	private static func hasSuspiciousEnvironment() -> Bool {
		// 只拦明确的插入库；DYLD_SHARED_REGION 等在部分环境可能存在，勿误杀
		if let value = getenv("DYLD_INSERT_LIBRARIES") {
			let s = String(cString: value).lowercased()
			// 空值忽略；含 frida/cycript 才杀
			if s.contains("frida") || s.contains("cycript") || s.contains("gadget") {
				return true
			}
		}
		return false
	}
	
	/// 只检测调试 / 动态插桩工具。
	/// 不检测 ellekit/substrate/libhooker 等越狱基建（本工具目标环境常见，会误杀）。
	private static func hasSuspiciousImages() -> Bool {
		let needles = [
			"frida",
			"frida-agent",
			"frida-gadget",
			"frida-helper",
			"gadget.dylib",
			"cycript",
			"cynject",
			"libcycript",
			"revealserver",
			"libswifttrace",
		]
		let count = _dyld_image_count()
		for i in 0..<count {
			guard let cName = _dyld_get_image_name(i) else { continue }
			let name = String(cString: cName).lowercased()
			// 忽略 App 包内资源路径误伤（例如自带的 ellekit.deb 文档）
			if name.contains(".app/") && (name.hasSuffix(".deb") || name.hasSuffix(".txt")) {
				continue
			}
			if needles.contains(where: { name.contains($0) }) {
				return true
			}
		}
		return false
	}
	
	/// 完整性：主二进制仍带 LC_CODE_SIGNATURE。
	/// 读文件失败时放行（避免沙盒/时序误杀）；解析成功但没有签名段才失败。
	private static func isCodeSignatureIntact() -> Bool {
		guard let exec = Bundle.main.executableURL else { return true }
		return machoHasCodeSignature(at: exec) ?? true
	}
	
	/// - Returns: `true` 有签名；`false` 确认无签名；`nil` 无法判定（放行）
	private static func machoHasCodeSignature(at url: URL) -> Bool? {
		guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
		defer { try? fh.close() }
		
		guard let magicData = try? fh.read(upToCount: 4), magicData.count == 4 else { return nil }
		let magic = magicData.withUnsafeBytes { $0.load(as: UInt32.self) }
		
		let MH_MAGIC_64: UInt32 = 0xfeedfacf
		let MH_CIGAM_64: UInt32 = 0xcffaedfe
		let FAT_MAGIC: UInt32 = 0xcafebabe
		let FAT_CIGAM: UInt32 = 0xbebafeca
		let LC_CODE_SIGNATURE: UInt32 = 0x1d
		
		func scanSlice(start: UInt64) -> Bool? {
			do {
				try fh.seek(toOffset: start)
				guard let hdr = try fh.read(upToCount: 32), hdr.count >= 28 else { return nil }
				let ncmds: UInt32 = hdr.withUnsafeBytes { buf in
					buf.load(fromByteOffset: 16, as: UInt32.self)
				}
				guard ncmds > 0, ncmds < 512 else { return nil }
				var offset = start + 32
				for _ in 0..<ncmds {
					try fh.seek(toOffset: offset)
					guard let cmdData = try fh.read(upToCount: 8), cmdData.count == 8 else { return nil }
					let (cmd, cmdsize): (UInt32, UInt32) = cmdData.withUnsafeBytes { buf in
						(buf.load(fromByteOffset: 0, as: UInt32.self),
						 buf.load(fromByteOffset: 4, as: UInt32.self))
					}
					if cmd == LC_CODE_SIGNATURE { return true }
					guard cmdsize >= 8 else { return nil }
					offset += UInt64(cmdsize)
				}
				return false
			} catch {
				return nil
			}
		}
		
		if magic == MH_MAGIC_64 || magic == MH_CIGAM_64 {
			return scanSlice(start: 0)
		}
		if magic == FAT_MAGIC || magic == FAT_CIGAM {
			try? fh.seek(toOffset: 0)
			guard let fat = try? fh.read(upToCount: 8), fat.count == 8 else { return nil }
			let nfat = fat.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self).bigEndian }
			guard nfat > 0, nfat < 16 else { return nil }
			try? fh.seek(toOffset: 8)
			guard let arch = try? fh.read(upToCount: 20), arch.count >= 12 else { return nil }
			let offset = arch.withUnsafeBytes { $0.load(fromByteOffset: 8, as: UInt32.self).bigEndian }
			return scanSlice(start: UInt64(offset))
		}
		return nil
	}
	
	private static func isBundleStructureIntact() -> Bool {
		guard let exec = Bundle.main.executableURL else { return false }
		guard FileManager.default.fileExists(atPath: exec.path) else { return false }
		guard Bundle.main.bundleIdentifier?.isEmpty == false else { return false }
		guard Bundle.main.infoDictionary?["CFBundleShortVersionString"] != nil else { return false }
		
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
		DispatchQueue.main.async {
			exit(0)
		}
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
