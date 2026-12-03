from pathlib import Path

source_path = Path("StikJITDependency/Sources/ScriptRunner.swift")
source = source_path.read_text(encoding="utf-8")

old = """        let commandBuffer = Self.makeBlessCommands(startAddress: address, pageCount: pageCount)

        for batchStart in stride(from: 0, to: pageCount, by: Self.commandsPerBatch) {
            let commandsInBatch = min(Self.commandsPerBatch, pageCount - batchStart)
            let byteOffset = batchStart * Self.jitPageCommandLength
            let byteCount = commandsInBatch * Self.jitPageCommandLength

            let sendError = commandBuffer.withUnsafeBytes { rawBuffer -> UnsafeMutablePointer<IdeviceFfiError>? in
                let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress!
                return debug_proxy_send_raw(debugProxy, base.advanced(by: byteOffset), UInt(byteCount))
            }
            if let sendError {
                recordExecutionError(IdeviceFFI.consume(sendError, fallback: "debug_proxy_send_raw"))
                return nil
            }

            for _ in 0..<commandsInBatch {
                var response: UnsafeMutablePointer<CChar>?
                let readError = debug_proxy_read_response(debugProxy, &response)
                if let response {
                    idevice_string_free(response)
                }
                if let readError {
                    recordExecutionError(IdeviceFFI.consume(readError, fallback: "debug_proxy_read_response"))
                    return nil
                }
            }
        }
"""

new = """        for batchStart in stride(from: 0, to: pageCount, by: Self.commandsPerBatch) {
            let commandsInBatch = min(Self.commandsPerBatch, pageCount - batchStart)
            let batchAddress = address + UInt64(batchStart) * Self.jitPageSize
            let commandBuffer = Self.makeBlessCommands(
                startAddress: batchAddress,
                pageCount: commandsInBatch
            )

            let byteCount = UInt(commandBuffer.count)
            let sendError = commandBuffer.withUnsafeBytes { rawBuffer -> UnsafeMutablePointer<IdeviceFfiError>? in
                guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                    return nil
                }
                return debug_proxy_send_raw(debugProxy, base, byteCount)
            }
            if let sendError {
                recordExecutionError(IdeviceFFI.consume(sendError, fallback: "debug_proxy_send_raw"))
                return nil
            }

            for _ in 0..<commandsInBatch {
                var response: UnsafeMutablePointer<CChar>?
                let readError = debug_proxy_read_response(debugProxy, &response)
                if let response {
                    idevice_string_free(response)
                }
                if let readError {
                    recordExecutionError(IdeviceFFI.consume(readError, fallback: "debug_proxy_read_response"))
                    return nil
                }
            }
        }
"""

if old not in source:
    raise SystemExit("StikJIT ScriptRunner batching block did not match the pinned 2.0.1 source")

source = source.replace(old, new, 1)
source_path.write_text(source, encoding="utf-8")
print("Applied bounded-memory JIT page-command batching (maximum 128 pages / 2,432 bytes per batch).")
