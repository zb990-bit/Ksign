//
//  ASRC4.swift
//  AltSourceKit
//
//  Standard RC4 (KSA/PRGA). No PKCS#7 padding, no IV.
//

import Foundation

enum ASRC4 {
	static func crypt(data: Data, key: Data) throws -> Data {
		guard !key.isEmpty else {
			throw ASEncryptedSourceError.invalidKey
		}

		var state = Array(UInt8(0)...UInt8(255))
		var j = 0
		for i in 0..<256 {
			j = (j + Int(state[i]) + Int(key[i % key.count])) & 0xff
			state.swapAt(i, j)
		}

		var i = 0
		j = 0
		var output = Data(count: data.count)
		for (offset, byte) in data.enumerated() {
			i = (i + 1) & 0xff
			j = (j + Int(state[i])) & 0xff
			state.swapAt(i, j)
			let streamByte = state[(Int(state[i]) + Int(state[j])) & 0xff]
			output[offset] = byte ^ streamByte
		}
		return output
	}
}
