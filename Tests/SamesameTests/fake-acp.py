#!/usr/bin/env python3
# Minimal ACP agent for tests: one text chunk, a read-only tool permission, an acting one, then the outcomes.
import json, sys
def send(o): sys.stdout.write(json.dumps(o) + "\n"); sys.stdout.flush()
def recv():
    return json.loads(sys.stdin.readline())
opts = [{"optionId": "yes", "kind": "allow_once"}, {"optionId": "no", "kind": "reject_once"}]
model, heard = "small", ""
while True:
    m = recv()
    if m.get("method") == "initialize": send({"jsonrpc": "2.0", "id": m["id"], "result": {"protocolVersion": 1}})
    elif m.get("method") == "session/new": send({"jsonrpc": "2.0", "id": m["id"], "result": {"sessionId": "s1",
        "models": {"currentModelId": "small", "availableModels": [{"modelId": "small", "name": "Small"}, {"modelId": "big", "name": "Big"}]}}})
    elif m.get("method") == "session/set_model": model = m["params"]["modelId"]; send({"jsonrpc": "2.0", "id": m["id"], "result": {}})
    elif m.get("method") == "session/prompt":
        def update(u): send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "s1", "update": u}})
        text = m["params"]["prompt"][0]["text"]
        if text.endswith("report"):
            # What the first message of this process carried, and whether the transcript came again.
            update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": f"model={model} {heard}" + (" twice" if "so far" in text else "")}})
            send({"jsonrpc": "2.0", "id": m["id"], "result": {"stopReason": "end_turn"}}); continue
        heard = heard or text
        update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "hi "}})
        answers = []
        for i, title in enumerate(["mcp__blue__tabs", "mcp__blue__click", "shell"]):
            update({"sessionUpdate": "tool_call", "toolCallId": str(i), "title": title, "rawInput": {"ref": "e1"}})
            send({"jsonrpc": "2.0", "id": 100 + i, "method": "session/request_permission",
                  "params": {"sessionId": "s1", "toolCall": {"title": title, "rawInput": {"ref": "e1"}}, "options": opts}})
            answers.append(recv()["result"]["outcome"].get("optionId"))
        update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": " ".join(answers)}})
        send({"jsonrpc": "2.0", "id": m["id"], "result": {"stopReason": "end_turn"}})
