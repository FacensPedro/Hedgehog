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


def patch(source, old, new, what):
    if source.count(old) != 1:
        raise SystemExit(f"StikJIT ScriptRunner {what} block did not match the pinned 2.0.1 source")
    return source.replace(old, new, 1)


# Hedgehog returns to the target app as soon as the debugger is attached: the script
# itself only returns when the session ends.
source = patch(source, """            return self.sendCommand(command) ?? ""
""", """            let response = self.sendCommand(command)
            if command.hasPrefix("vAttach;"), response?.hasPrefix("T") == true {
                self.progress("hedgehog:attached")
            }
            return response ?? ""
""", "send_command")

# A lost debug connection ends the script. It otherwise kept asking a dead connection
# for the next stop, for ever, and no other JIT request could start.
source = patch(source, """            recordExecutionError(IdeviceFFI.consume(error, fallback: "send_command"))
            return nil
""", """            recordExecutionError(IdeviceFFI.consume(error, fallback: "send_command"))
            if let current = JSContext.current() {
                current.exception = JSValue(newErrorFromMessage: "debug connection lost", in: current)
            }
            return nil
""", "connection error")
# Avoid flooding the main queue with per-breakpoint JavaScript log callbacks.
# Preserve initial context, periodic updates, and all warning/error messages.
source = patch(source, """        let log: @convention(block) (JSValue?) -> Void = { [weak self] value in
            self?.progress(value?.toString() ?? "")
        }
""", """        var logMessageCount = 0
        let log: @convention(block) (JSValue?) -> Void = { [weak self] value in
            guard let self else { return }
            logMessageCount += 1
            let message = value?.toString() ?? ""
            let normalized = message.lowercased()
            let isImportant = normalized.contains("error") || normalized.contains("failed") || normalized.contains("warning")
            if logMessageCount <= 8 || logMessageCount.isMultiple(of: 64) || isImportant {
                self.progress(message)
            }
        }
""", "JavaScript log throttling")

source_path.write_text(source, encoding="utf-8")
print("Applied bounded-memory JIT page-command batching (maximum 128 pages / 2,432 bytes per batch).")
