import JavaScriptCore

/// `run` (MCP) and `blue exec`: JavaScript where every browser tool is an async function, for several
/// steps in one call — `const t = await open("example.com"); return await snapshot({tab: 4})`.
/// A string argument fills the tool's first parameter. Each call passes the usual approval rule.
@MainActor
enum Exec {
    final class Once { var done = false }

    static func run(_ code: String, timeout: Double = 60) async throws -> String {
        let ctx = JSContext()!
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
                    nonisolated(unsafe) let resolve = resolve, reject = reject
                    nonisolated(unsafe) let args = args
                    Task { @MainActor in
                        do {
                            let (text, _) = try await Agent.gated(tool.name, args)
                            if ["click", "type", "fill", "press", "hover", "dialog"].contains(tool.name) {
                                let on = args["ref"] as? String ?? args["key"] as? String ?? (try? Agent.fields(args))?.keys.sorted().joined(separator: ", ") ?? ""
                                steps.append(("\(tool.name) \(on)", text))
                            }
                            resolve?.call(withArguments: [text])
                        } catch {
                            reject?.call(withArguments: ["\(error)"])
                        }
                    }
                }
            }
            ctx.setObject(fn, forKeyedSubscript: tool.name as NSString)
        }
        var syntax: String?
        ctx.exceptionHandler = { _, e in syntax = e?.toString() }
        guard let promise = ctx.evaluateScript("(async () => {\n\(code)\n})()"), syntax == nil else {
            throw AgentError(syntax ?? "script error")
        }
        // Strings cross the continuation (JSValue isn't Sendable).
        let result: String = try await withCheckedThrowingContinuation { c in
            let once = Once()
            func finish(_ r: Result<String, Error>) { if !once.done { once.done = true; c.resume(with: r) } }
            let ok: @convention(block) (JSValue) -> Void = { v in
                finish(.success(v.isUndefined ? "" : v.isString ? v.toString()
                    : ctx.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [v, NSNull(), 1]).toString()))
            }
            let fail: @convention(block) (JSValue) -> Void = { finish(.failure(AgentError($0.toString()))) }
            promise.invokeMethod("then", withArguments: [JSValue(object: ok, in: ctx)!, JSValue(object: fail, in: ctx)!])
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeout))
                finish(.failure(AgentError("timed out after \(Int(timeout))s")))
            }
        }
        let trace = steps.filter { !result.contains($0.answer) }.map { step in
            // Drop the tab, title and address that head every answer.
            "\(step.did) → " + (step.answer.range(of: "\n\n").map { String(step.answer[$0.upperBound...]) } ?? step.answer).prefix(1500)
        }
        return (logs + trace + [result]).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
