//
//  AppRuntimeGuard.swift
//  Ksign
//
//  反调试 + 完整性自检（Release）。
//  - 不误杀：KYQ/侧载重签、改图标、改显示名、改版本、改 Bundle ID
//  - 不误杀：越狱 Substrate / ElleKit 等系统级注入
//  - 拦：调试器附加、Frida/Cycript 插桩、主程序被掏空/去签名
//  - 结果经加密接口上报 i.kyzsalist.cn
//

import Foundation
import UIKit
import Darwin
import MachO

enum AppRuntimeGuard {
	private static var started = false
	private static var timer: DispatchSourceTimer?
	
	static func start() {
		#if DEBUG
		return
		#else
		guard !started else { return }
		started = true
		
		denyDebuggerAttach()
		
		let report = runChecks()
		Task.detached(priority: .utility) {
			await reportToServer(report)
		}
		if report.shouldTerminate {
			presentSecurityNotice(details: report.detailItems)
			return
		}
		
		startPeriodicScan()
		
		NotificationCenter.default.addObserver(
			forName: UIApplication.willEnterForegroundNotification,
			object: nil,
			queue: .main
		) { _ in evaluate() }
		NotificationCenter.default.addObserver(
			forName: UIApplication.didBecomeActiveNotification,
			object: nil,
			queue: .main
		) { _ in evaluate() }
		#endif
	}
	
	#if !DEBUG
	private struct CheckReport {
		var debugged = false
		var badParent = false
		var fridaEnv = false
		var fridaImage = false
		var execMissing = false
		var execTooSmall = false
		var noCodeSignature = false
		var fridaImageNames: [String] = []
		
		var shouldTerminate: Bool {
			debugged || badParent || fridaEnv || fridaImage
				|| execMissing || execTooSmall || noCodeSignature
		}

		var detailItems: [String] {
			var items: [String] = []
			if debugged { items.append("调试器附加") }
			if badParent { items.append("调试父进程") }
			if fridaEnv { items.append("Frida / Cycript 环境") }
			items.append(contentsOf: fridaImageNames)
			if execMissing { items.append("主程序缺失") }
			if execTooSmall { items.append("主程序体积异常") }
			if noCodeSignature { items.append("缺少代码签名") }
			return items
		}
		
		func asJSON(udid: String?) -> [String: Any] {
			[
				"udid": udid ?? "",
				"app_version": Bundle.main.version,
				"bundle_id": Bundle.main.bundleIdentifier ?? "",
				"ios_version": UIDevice.current.systemVersion,
				"model": DeviceModelInfo.displayName,
				"ts": Int(Date().timeIntervalSince1970),
				"checks": [
					"debugged": debugged,
					"bad_parent": badParent,
					"frida_env": fridaEnv,
					"frida_image": fridaImage,
					"exec_missing": execMissing,
					"exec_too_small": execTooSmall,
					"no_code_signature": noCodeSignature,
				] as [String: Bool],
				"ok": !shouldTerminate,
			]
		}
	}
	
	private static func evaluate() {
		denyDebuggerAttach()
		let report = runChecks()
		if report.shouldTerminate {
			Task.detached(priority: .utility) { await reportToServer(report) }
			presentSecurityNotice(details: report.detailItems)
		}
	}
	
	private static func startPeriodicScan() {
		let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
		t.schedule(deadline: .now() + 4.0, repeating: 6.0, leeway: .milliseconds(600))
		t.setEventHandler { evaluate() }
		t.resume()
		timer = t
	}
	
	// MARK: - Anti-debug（不含越狱 hook 基建）
	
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
		guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return false }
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
		return ["debugserver", "lldb", "gdb", "developer_disk"].contains { parent.contains($0) }
	}
	
	private static func hasFridaEnvironment() -> Bool {
		guard let value = getenv("DYLD_INSERT_LIBRARIES") else { return false }
		let s = String(cString: value).lowercased()
		return s.contains("frida") || s.contains("cycript") || s.contains("gadget")
	}
	
	private static func matchedFridaImages() -> [String] {
		let needles = [
			"frida", "frida-agent", "frida-gadget", "frida-helper",
			"gadget.dylib", "cycript", "cynject", "libcycript",
		]
		var matched: [String] = []
		let count = _dyld_image_count()
		for i in 0..<count {
			guard let cName = _dyld_get_image_name(i) else { continue }
			let path = String(cString: cName)
			let name = path.lowercased()
			if name.contains(".app/") { continue } // 包内资源（如 ellekit.deb）不算注入
			if needles.contains(where: { name.contains($0) }) {
				let file = (path as NSString).lastPathComponent
				if !file.isEmpty, !matched.contains(file) {
					matched.append(file)
				}
			}
		}
		return matched
	}
	
	// MARK: - Integrity（忽略重签改名/图标/版本）
	
	private static func runChecks() -> CheckReport {
		var r = CheckReport()
		r.debugged = isBeingDebugged()
		r.badParent = hasSuspiciousParent()
		r.fridaEnv = hasFridaEnvironment()
		r.fridaImageNames = matchedFridaImages()
		r.fridaImage = !r.fridaImageNames.isEmpty
		
		// 不校验 CFBundleDisplayName / 图标 / MARKETING_VERSION / Bundle ID
		// （KYQ 重签常改这些，属常规分发）
		guard let exec = Bundle.main.executableURL else {
			r.execMissing = true
			return r
		}
		if !FileManager.default.fileExists(atPath: exec.path) {
			r.execMissing = true
			return r
		}
		if let attrs = try? FileManager.default.attributesOfItem(atPath: exec.path),
		   let size = attrs[.size] as? NSNumber,
		   size.intValue < 64_000 {
			r.execTooSmall = true
		}
		// 重签仍会保留 LC_CODE_SIGNATURE；被掏空替换时常丢失
		if let hasCS = machoHasCodeSignature(at: exec), hasCS == false {
			r.noCodeSignature = true
		}
		return r
	}
	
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
				let ncmds: UInt32 = hdr.withUnsafeBytes { $0.load(fromByteOffset: 16, as: UInt32.self) }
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
	
	// MARK: - Encrypted report
	
	private static func reportToServer(_ report: CheckReport) async {
		let udid = await MainActor.run { BoundDeviceUDID.current }
		let payload = report.asJSON(udid: udid)
		guard let body = try? APICrypto.sealJSONObject(payload) else { return }
		
		let urls = [
			URL(string: "https://i.kyzsalist.cn/api/integrity.php")!,
			URL(string: "https://i.kyzsalist.cn/api/integrity")!,
		]
		for url in urls {
			var req = URLRequest(url: url)
			req.httpMethod = "POST"
			req.setValue("application/json", forHTTPHeaderField: "Content-Type")
			req.setValue("Ksign/\(Bundle.main.version)", forHTTPHeaderField: "User-Agent")
			req.setValue("1", forHTTPHeaderField: "X-Ksign-Enc")
			req.timeoutInterval = 10
			req.httpBody = body
			if let (data, resp) = try? await URLSession.shared.data(for: req),
			   let http = resp as? HTTPURLResponse,
			   (200..<300).contains(http.statusCode),
			   let obj = try? APICrypto.openJSONObjectCompatible(data),
			   let status = (obj["status"] as? String)?.lowercased(),
			   status == "block" || status == "fail" {
				presentSecurityNotice(details: report.shouldTerminate ? report.detailItems : ["服务器判定拦截"])
				return
			}
		}
	}
	
	private static func presentSecurityNotice(details: [String]) {
		let notice = AppLockNotice(
			kind: .security,
			title: "你已被停止使用",
			message: "检测到调试工具、外部注入或程序被改动，已停止使用。请卸载后重新安装官方版本。",
			details: details,
			exitAfter: 8
		)
		Task { @MainActor in
			AppLockWindow.present(notice)
		}
	}
	#endif
}

#if !DEBUG
@_silgen_name("ptrace")
func ptrace(_ request: Int32, _ pid: Int32, _ addr: UnsafeRawPointer?, _ data: Int32) -> Int32
#endif
