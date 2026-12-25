#!/usr/bin/env python3
# Minimal ACP agent for tests: one text chunk, a read-only tool permission, an acting one, then the outcomes.
# Called cursor-agent, it names tools the way Cursor does and tells what it can reach.
import json, os, sys
cursor = sys.argv[0].endswith('cursor-agent')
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
        if cursor and text.endswith("reach"):
            def reads(p):
                try: open(p).read(); return "read"
                except OSError as e: return type(e).__name__
            real = os.environ["REAL"] if "REAL" in os.environ else os.path.expanduser("~" + os.environ["USER"])
            rules = json.load(open(os.path.expanduser("~/.cursor/cli-config.json")))["permissions"]
            seen = {"home": os.environ["HOME"], "theirs": reads(real + "/.cursor/blue-test.json"), "deny": rules["deny"], "allow": rules["allow"], "key": os.environ.get("CURSOR_API_KEY")}
            update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": json.dumps(seen)}})
            send({"jsonrpc": "2.0", "id": m["id"], "result": {"stopReason": "end_turn"}}); continue
        if text.endswith("report"):
            # What the first message of this process carried, and whether the transcript came again.
            update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": f"model={model} {heard}" + (" twice" if "so far" in text else "")}})
            send({"jsonrpc": "2.0", "id": m["id"], "result": {"stopReason": "end_turn"}}); continue
        heard = heard or text
        update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "hi "}})
        answers = []
        titles = ["blue-tabs: tabs", "blue-click: click", "`blue-tabs: tabs`", "other-tabs: tabs", "blue-tabs: click"] if cursor else ["mcp__blue__tabs", "mcp__blue__click", "shell"]
        for i, title in enumerate(titles):
            if cursor and title.startswith("blue-"):
                update({"sessionUpdate": "tool_call", "toolCallId": str(i), "title": "MCP: tool", "rawInput": {}})
                update({"sessionUpdate": "tool_call_update", "toolCallId": str(i), "title": title, "rawInput": {"providerIdentifier": "blue", "toolName": title.split(": ")[1], "args": {"ref": "e1"}}})
                update({"sessionUpdate": "tool_call_update", "toolCallId": str(i), "status": "in_progress"})
            else: update({"sessionUpdate": "tool_call", "toolCallId": str(i), "title": title, "rawInput": {"ref": "e1"}})
            send({"jsonrpc": "2.0", "id": 100 + i, "method": "session/request_permission",
                  "params": {"sessionId": "s1", "toolCall": {"title": title, "rawInput": {"ref": "e1"}}, "options": opts}})
            answers.append(recv()["result"]["outcome"].get("optionId"))
        update({"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": " ".join(answers)}})
        send({"jsonrpc": "2.0", "id": m["id"], "result": {"stopReason": "end_turn"}})
