#!/usr/bin/env python3
# Minimal `pi --mode rpc` for tests: text, a tool call, a failure, an endless turn that waits for abort.
import json, os, sys
def send(o): sys.stdout.write(json.dumps(o) + "\n"); sys.stdout.flush()
def say(t): send({"type": "message_update", "assistantMessageEvent": {"type": "text_delta", "delta": t}})
def end(reason="stop", error=None): send({"type": "message_end", "message": {"role": "assistant", "stopReason": reason, "errorMessage": error}})
models = [{"provider": "one", "id": "small", "name": "Small", "input": ["text", "image"]}, {"provider": "two", "id": "lab/big", "name": "Big", "input": ["text"]}]
model = models[0]
for line in sys.stdin:
    m = json.loads(line)
    kind, id = m["type"], m.get("id")
    def answer(data=None): send({"id": id, "type": "response", "command": kind, "success": True, "data": data})
    if kind == "get_state": answer({"sessionId": "s1", "model": model})
    elif kind == "get_available_models": answer({"models": models})
    elif kind == "set_model": model = next(x for x in models if (x["provider"], x["id"]) == (m["provider"], m["modelId"])); answer(model)
    elif kind == "abort": answer(); end("aborted"); send({"type": "agent_settled", "aborted": True})
    elif kind == "prompt":
        text = m["message"]
        if text.endswith("refuse"): send({"id": id, "type": "response", "command": kind, "success": False, "error": "no key"}); continue
        answer({"disposition": "started"})
        if text.endswith("files"): say(json.dumps([[p["type"], p["mimeType"]] for p in m["images"]])); end(); send({"type": "agent_settled", "aborted": False}); continue
        if text.endswith("wait"): say("waiting"); continue
        if text.endswith("fail"): end("error", "overloaded")
        elif text.endswith("again"): end("error", "overloaded"); say("made it"); end()
        elif text.endswith("report"):
            server = json.loads(os.environ["PI_BLUE_SERVER"])
            say(json.dumps({"model": model["id"], "args": sys.argv[1:], "server": server, "plugin": open(sys.argv[sys.argv.index("builtin:mcp") + 2]).read(),
                            "keys": sorted(k for k in os.environ if k.endswith("_API_KEY") or k.endswith("_TOKEN"))})); end()
        else:
            say("hi "); end("toolUse")
            send({"type": "tool_execution_start", "toolName": "mcp__blue__tabs", "args": {}})
            say("one tab"); end()
        send({"type": "agent_settled", "aborted": False})
