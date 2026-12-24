import JavaScriptCore

/// `run` (MCP) and `blue exec`: JavaScript where every browser tool is an async function, for several
/// steps in one call — `const t = await open("example.com"); return await snapshot({tab: 4})`.
/// A string argument fills the tool's first parameter. Each call passes the usual approval rule.
@MainActor
enum Exec {
    /// One script on its way. Once it is answered, whatever the answer, nothing of it happens any more: its steps are
    /// cancelled, their questions with them, and its JavaScript hears nothing it could go on from.
    @MainActor final class Script {
        let session = Agent.session
        fileprivate var steps: [UUID: Task<Void, Never>] = [:]
        /// Its questions on screen: while the user thinks, its time doesn't run.
        var asking = 0
        fileprivate(set) var over = false
        fileprivate var answer: (Result<String, any Error>) -> Void = { _ in }

        fileprivate func end(_ r: Result<String, any Error>) {
            guard !over else { return }
            over = true
            steps.values.forEach { $0.cancel() }
            answer(r)
        }
    }

    private static var live: [Script] = []

    /// A stopped agent's scripts end with it (nil = every agent's).
    static func stop(from session: String?) {
        for s in live where session == nil || s.session == session { s.end(.failure(AgentError("stopped by the user"))) }
    }

    static func run(_ code: String, timeout: Double = 60) async throws -> String {
        let ctx = JSContext()!, script = Script()
        live.append(script)
        defer { live.removeAll { $0 === script } }
        Agent.limit(ctx, seconds: 2)
        var logs: [String] = []
        // What each action changed, so the agent needn't look again even if the script doesn't return it.
        var steps: [(did: String, answer: String)] = []
        let log: @convention(block) (JSValue) -> Void = { logs.append($0.toString()) }
        ctx.setObject(log, forKeyedSubscript: "log" as NSString)
        for tool in CLI.innerTools where !["run", "sign_in", "handoff"].contains(tool.name) { // those wait for the user, longer than a script may run
            let fn: @convention(block) (JSValue) -> JSValue = { arg in
                var args: [String: Any] = [:]
                if arg.isString { args[tool.params.first ?? "url"] = arg.toString() }
                else if arg.isObject { args = arg.toDictionary() as? [String: Any] ?? [:] }
                let ctx = JSContext.current()!
                return JSValue(newPromiseIn: ctx) { resolve, reject in
                    guard !script.over else { return }
                    nonisolated(unsafe) let resolve = resolve, reject = reject
                    nonisolated(unsafe) let args = args
                    let id = UUID()
                    script.steps[id] = Task { @MainActor in
                        let r = await Result { try await Agent.gated(tool.name, args).0 }
                        script.steps[id] = nil
                        guard !script.over else { return }
                        switch r {
                        case .success(let text):
                            if ["click", "type", "fill", "press", "hover", "dialog", "upload", "download", "save", "scroll", "drag"].contains(tool.name) {
                                let on = args["ref"] as? String ?? args["key"] as? String ?? args["from"] as? String ?? args["to"] as? String ?? args["at"] as? String ?? (try? Agent.fields(args))?.keys.sorted().joined(separator: ", ") ?? ""
                                steps.append(("\(tool.name) \(on)", text))
                            }
                            resolve?.call(withArguments: [text])
                        case .failure(let error):
                            reject?.call(withArguments: ["\(error)"])
                        }
                    }
                }
            }
            ctx.setObject(fn, forKeyedSubscript: tool.name as NSString)
        }
        var syntax: String?
        ctx.exceptionHandler = { _, e in syntax = e?.toString() }
        guard let promise = Agent.$script.withValue(script, operation: { ctx.evaluateScript("(async () => {\n\(code)\n})()") }), syntax == nil else {
            let error = AgentError(syntax ?? "script error")
            script.end(.failure(error)) // it may have begun something before it broke
            throw error
        }
        let clock = Task { @MainActor in
            var left = timeout, last = Date.now
            while left > 0 {
                try await Task.sleep(for: .milliseconds(100))
                if script.asking == 0 { left -= Date.now.timeIntervalSince(last) }
                last = .now
            }
            // It may have acted: an agent that doesn't know would do it all again.
            let did = steps.isEmpty ? "" : " Done before that: " + steps.map(\.did).joined(separator: ", ") + "."
            script.end(.failure(AgentError("timed out after \(Int(timeout))s, and nothing more of it will happen.\(did) Look at the page before trying again.")))
        }
        defer { clock.cancel() }
        // Strings cross the continuation (JSValue isn't Sendable).
        let result: String = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                script.answer = { c.resume(with: $0) }
                let ok: @convention(block) (JSValue) -> Void = { v in
                    let text: String = v.isUndefined ? "" : v.isString ? v.toString()
                        : ctx.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [v, NSNull(), 1]).toString()
                    // Steps it didn't `await` belong to it too: the answer comes after them.
                    Task { @MainActor in
                        while let step = script.steps.values.first { await step.value }
                        script.end(.success(text))
                    }
                }
                let fail: @convention(block) (JSValue) -> Void = { script.end(.failure(AgentError($0.toString()))) }
                promise.invokeMethod("then", withArguments: [JSValue(object: ok, in: ctx)!, JSValue(object: fail, in: ctx)!])
            }
        } onCancel: { Task { @MainActor in script.end(.failure(CancellationError())) } }
        let trace = steps.filter { !result.contains($0.answer) }.map { step in
            // Drop the tab, title and address that head every answer.
            "\(step.did) → " + (step.answer.range(of: "\n\n").map { String(step.answer[$0.upperBound...]) } ?? step.answer).prefix(1500)
        }
        return (logs + trace + [result]).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

extension Agent {
    /// The script a step belongs to; nil = it was called by itself.
    @TaskLocal static var script: Exec.Script?
}
