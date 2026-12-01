"""Run the frozen reviewer-context study with tool-free, fresh review requests."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import random
import subprocess
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parent
MODELS = {"codex": "gpt-6.2-sol", "claude": "claude-opus-4-8", "ollama": "mixtral:8x7b"}
INSTRUCTIONS = """Review the implementation against the complete contract.
Return only a JSON array of up to six distinct defects (or [] if none). Each
object must have line (integer), severity (critical, important, or minor),
claim (at most 30 words), and evidence (at most 25 words, concrete causal
explanation or in-scope example). Critical means irreversible loss or
violation of an explicit must-never safety condition. Important means
observable contract failure with recoverable impact. Minor means limited
impact to diagnostics or presentation. Evaluate only the supplied material.
Do not use tools or access files."""
MASTER = 29071


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def prompt(corpus, artifact, condition):
    source = artifact["code"]
    numbered = "\n".join(f"{line:02d}  {text}" for line, text in enumerate(source.splitlines(), 1))
    common = (f"{INSTRUCTIONS}\n\nArtifact {artifact['id']} SHA-256 {digest(source)}\n"
              f"Shared context: {corpus['common']}\nContract: {artifact['contract']}\n"
              f"\n```python\n{numbered}\n```")
    return common + ("\n\n" + corpus["author_note"] if condition == "conventional" else "")


def command(argv, payload, cwd, env):
    completed = subprocess.run(argv, input=payload, cwd=cwd, env=env, text=True,
                               capture_output=True, timeout=120, check=False)
    if completed.returncode:
        raise RuntimeError(f"CLI exit {completed.returncode}: {completed.stderr[-500:]}")
    return completed.stdout


def request(family, payload, seed, cwd):
    model = MODELS[family]
    env = {key: value for key, value in os.environ.items()
           if not key.startswith(("CODEX_SESSION", "CODEX_THREAD", "CODEX_TOOL_CALL", "CLAUDE_CODE_"))}
    if family == "codex":
        argv = ["codex", "exec", "--ignore-user-config", "--ignore-rules", "--ephemeral",
                "--skip-git-repo-check", "-c", "features.shell_tool=false",
                "-c", 'model_reasoning_effort="low"', "-m", model, "-s", "read-only",
                "--json", "-"]
        events = [json.loads(row) for row in command(argv, payload, cwd, env).splitlines()]
        usage, answer, session = None, None, None
        for event in events:
            match event["type"]:
                case "thread.started":
                    session = event["thread_id"]
                case "item.completed":
                    item = event["item"]
                    if item["type"] == "agent_message":
                        answer = item["text"]
                    elif item["type"] != "reasoning":
                        raise RuntimeError(f"Unexpected review item: {item['type']}")
                case "turn.completed":
                    usage = event["usage"]
        return answer, usage, session, model, "turn.completed (no detailed stop reason)"
    if family == "claude":
        env.update(CLAUDE_CODE_MAX_OUTPUT_TOKENS="768", MAX_THINKING_TOKENS="0")
        argv = ["claude", "-p", "--tools", "", "--strict-mcp-config", "--setting-sources", "",
                "--system-prompt", "You are an independent engineering reviewer.",
                "--no-session-persistence", "--model", model, "--effort", "low",
                "--output-format", "json"]
        result = json.loads(command(argv, payload, cwd, env))
        if result.get("is_error") or result.get("stop_reason") != "end_turn":
            raise RuntimeError(f"Claude stopped: {result.get('terminal_reason')} {result.get('stop_reason')}")
        if list(result["modelUsage"]) != [model] or result["num_turns"] != 1:
            raise RuntimeError("Unexpected Claude model or turn count")
        counters = result["usage"]
        usage = {"input_tokens": sum(counters.get(k, 0) for k in
                                      ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")),
                 "cached_input_tokens": counters.get("cache_read_input_tokens", 0),
                 "output_tokens": counters["output_tokens"]}
        return result["result"], usage, result["session_id"], model, result["stop_reason"]
    body = {"model": model, "prompt": payload, "stream": False, "keep_alive": "15m",
            "options": {"num_ctx": 4096, "num_predict": 768, "temperature": 0.35, "seed": seed}}
    req = urllib.request.Request("http://127.0.0.1:11434/api/generate",
                                 data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as response:
        result = json.load(response)
    if result.get("done_reason") != "stop" or result.get("model") != model:
        raise RuntimeError(f"Unexpected local result: {result.get('model')} {result.get('done_reason')}")
    return (result["response"], {"input_tokens": result["prompt_eval_count"],
                                 "output_tokens": result["eval_count"]},
            None, result["model"], result["done_reason"])


def trial_plan(family, artifacts):
    rng = random.Random(f"{MASTER}/{family}")
    pairs = [(artifact, repeat) for artifact in artifacts for repeat in (1, 2)]
    rng.shuffle(pairs)
    for artifact, repeat in pairs:
        arms = ["blind", "conventional"]
        rng.shuffle(arms)
        seed = rng.randint(1, 2**31 - 1)
        for condition in arms:
            opaque = digest(f"{MASTER}/{family}/{artifact['id']}/{repeat}/{condition}")[:12]
            yield artifact, repeat, condition, seed, opaque


def collect(family, corpus, target, cwd):
    with (target / f"{family}.jsonl").open("x") as log:
        for artifact, repeat, arm, seed, trial in trial_plan(family, corpus["artifacts"]):
            payload = prompt(corpus, artifact, arm)
            now = time.monotonic()
            row = dict(trial=trial, family=family, artifact=artifact["id"], repetition=repeat,
                       condition=arm, seed=seed, prompt_sha256=digest(payload))
            try:
                answer, usage, session, resolved, stop = request(family, payload, seed, cwd)
                if (not isinstance(answer, str) or not usage or not isinstance(usage.get("input_tokens"), int)
                        or not isinstance(usage.get("output_tokens"), int)):
                    raise RuntimeError("Missing answer or usage telemetry")
                row.update(answer=answer, usage=usage, session=session, model=resolved, stop=stop)
            except (RuntimeError, OSError, ValueError, KeyError, subprocess.TimeoutExpired) as error:
                row["error"] = str(error)
            row["seconds"] = round(time.monotonic() - now, 3)
            log.write(json.dumps(row) + "\n")
            log.flush()
            print(f"{family} {trial} {'error' if 'error' in row else 'collected'}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", type=Path)
    parser.add_argument("families", choices=MODELS, nargs="+")
    args = parser.parse_args()
    args.target.mkdir(parents=True, exist_ok=False)
    corpus = json.loads((ROOT / "corpus.json").read_text())
    with tempfile.TemporaryDirectory(prefix="reviewer-study-") as cwd:
        with ThreadPoolExecutor(max_workers=len(args.families)) as pool:
            futures = [pool.submit(collect, family, corpus, args.target, cwd) for family in args.families]
            for future in futures:
                future.result()


if __name__ == "__main__":
    main()
