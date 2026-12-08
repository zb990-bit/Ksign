//
//  LogMessageLocalizer.swift
//  Ksign
//
//  将 stdout / Zsign 英文日志转成中文，供「日志查看」与导出共用。
//

import Foundation

enum LogMessageLocalizer {
	/// 去掉 ANSI 颜色码后，按常见模式汉化一行日志。
	static func localize(_ raw: String) -> String {
		var line = stripANSI(raw)
		guard !line.isEmpty else { return line }

		// 固定短语（先长后短，避免误伤）
		let exact: [(String, String)] = [
			(">>> Failed to change path in one of the architectures!", ">>> 某个 CPU 架构下修改路径失败！"),
			(">>> Old Dylib Path Not Found:", ">>> 未找到旧的动态库路径："),
			(">>> Failed to change dylib path.", ">>> 动态库路径修改失败。"),
			(">>> Dylib injected successfully!", ">>> 动态库注入成功！"),
			(">>> No enough CodeSignature space", ">>> 代码签名空间不足"),
			(">>> Realloc CodeSignature space...", ">>> 正在重新分配代码签名空间…"),
			(">>> Can't find CodeSignature segment!", ">>> 找不到代码签名段！"),
			(">>> Signed OK!", ">>> 签名成功！"),
			(">>> Done.", ">>> 完成。"),
			(">>> Success!", ">>> 成功！"),
			(">>> Change DyLib Path:", ">>> 修改动态库路径："),
			(">>> InjectDylib:", ">>> 注入动态库："),
			(">>> Signing:", ">>> 开始签名："),
			(">>> AppName:", ">>> 应用名称："),
			(">>> BundleId:", ">>> 包名(Bundle ID)："),
			(">>> BundleName:", ">>> 应用显示名："),
			(">>> BundleVersion:", ">>> 版本号："),
			(">>> Version:", ">>> 版本号："),
			(">>> TeamId:", ">>> 团队 ID："),
			(">>> SubjectCN:", ">>> 证书主体："),
			(">>> ReadCache:", ">>> 读取缓存："),
			(">>> Exclude MobileProvision:", ">>> 排除描述文件："),
			(">>> SignFile:", ">>> 签名文件："),
			(">>> SignFolder:", ">>> 签名文件夹："),
			(">>> Removed embedded.mobileprovision", ">>> 已移除 embedded.mobileprovision"),
			(">>> Enabled documents support", ">>> 已开启文档支持"),
			(">>> Removed UISupportedDevices", ">>> 已移除 UISupportedDevices"),
			(">>> MinimumOSVersion:", ">>> 最低系统版本："),
			(">>> Removed ", ">>> 已删除 "),
			(">>> Warning: Skipping non-Mach-O file:", ">>> 警告：跳过非 Mach-O 文件："),
			(">>> Can't find app's Info.plist!", ">>> 找不到应用的 Info.plist！"),
			(">>> Can't find Plugin's Info.plist!", ">>> 找不到插件的 Info.plist！"),
			(">>> Can't parse BundleExecute file!", ">>> 无法解析主可执行文件！"),
			(">>> Can't find app folder!", ">>> 找不到应用目录！"),
			(">>> Create CodeResources failed!", ">>> 创建 CodeResources 失败！"),
			(">>> Can't write embedded.mobileprovision!", ">>> 无法写入描述文件！"),
			(">>> Invalid path!", ">>> 路径无效！"),
			(">>> Unzip failed!", ">>> 解压失败！"),
			(">>> Unzip:", ">>> 解压："),
			("SSL certificates downloaded successfully", "SSL 证书下载成功"),
			("Failed to download SSL certificates", "SSL 证书下载失败"),
			("Error exporting logs:", "导出日志失败："),
		]

		for (en, zh) in exact {
			if line.contains(en) {
				line = line.replacingOccurrences(of: en, with: zh)
			}
		}

		// 带变量的模式
		line = replace(line, #"^Path change result for (.+): (true|false)$"#) { m in
			let name = m[1]
			let ok = m[2] == "true"
			return "路径替换结果（\(name)）：\(ok ? "成功" : "失败/未改到")"
		}
		line = replace(line, #"^Inject result for (.+): (true|false)$"#) { m in
			let name = m[1]
			let ok = m[2] == "true"
			return "注入结果（\(name)）：\(ok ? "成功" : "失败")"
		}
		line = replace(line, #"^Directory does not exist: (.+)\. Skipping\.$"#) { m in
			"目录不存在：\(m[1])。已跳过。"
		}
		line = replace(line, #"^\[([0-9A-Fa-f-]{36})\] Moved Payload to: (.+)$"#) { m in
			"[\(m[1])] 已将 Payload 移至：\(m[2])"
		}
		line = replace(line, #"^\[([0-9A-Fa-f-]{36})\] Moved App to: (.+)$"#) { m in
			"[\(m[1])] 已将 App 移至：\(m[2])"
		}
		line = replace(line, #"^\[ NOTICE \]\s*Server started on\s*(.+)$"#) { m in
			"[ 通知 ] 本地安装服务已启动：\(m[1])"
		}
		line = replace(line, #"^\[ INFO \]\s*HEAD\s+(.+)$"#) { m in
			"[ 信息 ] 探测下载(HEAD) \(m[1])"
		}
		line = replace(line, #"^\[ INFO \]\s*GET\s+(.+)$"#) { m in
			"[ 信息 ] 开始下载(GET) \(m[1])"
		}
		line = replace(line, #"^\[ INFO \]\s*POST\s+(.+)$"#) { m in
			"[ 信息 ] 提交请求(POST) \(m[1])"
		}
		line = replace(line, #"\[request-id:\s*"#) { _ in
			"[请求编号: "
		}
		line = replace(line, #">>> No enough CodeSignature space \(now: (\d+), need: (\d+)\)\."#) { m in
			">>> 代码签名空间不足（当前：\(m[1])，需要：\(m[2])）。"
		}
		line = line.replacingOccurrences(of: "(weak)", with: "（弱引用）")
		line = line.replacingOccurrences(of: "(Ad-hoc)", with: "（个人签名）")
		line = line.replacingOccurrences(of: "iPhone Distribution:", with: "iPhone 分发证书：")
		line = line.replacingOccurrences(of: "iPhone Developer:", with: "iPhone 开发证书：")

		return line
	}

	static func stripANSI(_ text: String) -> String {
		guard let regex = try? NSRegularExpression(pattern: #"\u001B\[[0-9;]*m"#) else {
			return text
		}
		let range = NSRange(text.startIndex..., in: text)
		return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
	}

	private static func replace(
		_ input: String,
		_ pattern: String,
		_ transform: ([String]) -> String
	) -> String {
		guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
		let ns = input as NSString
		let full = NSRange(location: 0, length: ns.length)
		guard let match = regex.firstMatch(in: input, range: full) else { return input }
		var groups: [String] = [ns.substring(with: match.range)]
		for i in 1..<match.numberOfRanges {
			let r = match.range(at: i)
			groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
		}
		let replaced = transform(groups)
		return ns.replacingCharacters(in: match.range, with: replaced)
	}
}
