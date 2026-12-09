#!/usr/bin/env python3
"""Ask the HHM agent every question in questions.json and check the answers."""

import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
NO_ANSWER = re.compile(
    r"could(?: not|n't) find|do(?: not|n't) have|no (?:information|record|data|details)|"
    r"not (?:available|able to find|found|in the (?:records|data))|insufficient|unable to find|no evidence",
    re.I,
)
FAILED_RUN = "Sorry, I couldn't get an answer"


def ask(url, question, timeout, api_key=None):
    body = json.dumps({"session_id": f"eval-{uuid.uuid4()}", "message": question, "context": {}}).encode()
    headers = {"Content-Type": "application/json"}
    if api_key:
        headers["x-api-key"] = api_key
    req = urllib.request.Request(url, data=body, headers=headers)
    start = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            answer = json.load(resp).get("response", "")
            return answer, None, time.monotonic() - start
    except urllib.error.HTTPError as e:
        return "", f"HTTP {e.code}: {e.read().decode(errors='replace')[:200]}", time.monotonic() - start
    except Exception as e:
        return "", f"{type(e).__name__}: {e}", time.monotonic() - start


def grade(case, answer, error):
    if error:
        return "ERROR", error
    if answer.startswith(FAILED_RUN):
        return "ERROR", "agent run failed (see agent log)"
    if case.get("expectNoAnswer"):
        return ("PASS", "") if NO_ANSWER.search(answer) else ("FAIL", "expected a 'no information' answer")
    flat = answer.lower().replace(",", "")
    missing = [m for m in case["mustContain"] if m.lower().replace(",", "") not in flat]
    return ("PASS", "") if not missing else ("FAIL", "missing: " + ", ".join(missing))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--url", default="http://localhost:8000/chat")
    p.add_argument("--api-key", default=os.environ.get("HHM_AGENT_API_KEY"),
                   help="x-api-key for a deployed agent (default: $HHM_AGENT_API_KEY)")
    p.add_argument("--questions", default=str(HERE / "questions.json"))
    p.add_argument("--only", help="comma-separated ids or id prefixes, e.g. readme,cal-01")
    p.add_argument("--parallel", type=int, default=3)
    p.add_argument("--timeout", type=int, default=300)
    args = p.parse_args()

    cases = json.loads(Path(args.questions).read_text())
    if args.only:
        wanted = [w.strip() for w in args.only.split(",")]
        cases = [c for c in cases if any(c["id"] == w or c["id"].startswith(w) for w in wanted)]

    with ThreadPoolExecutor(max_workers=args.parallel) as pool:
        replies = list(pool.map(lambda c: ask(args.url, c["question"], args.timeout, args.api_key), cases))

    results = []
    for case, (answer, error, secs) in zip(cases, replies):
        status, why = grade(case, answer, error)
        results.append({**case, "status": status, "why": why, "seconds": round(secs, 1), "answer": answer})
        print(f"{status:5} {case['id']:10} {secs:6.1f}s  {case['question'][:70]}" + (f"\n      -> {why}" if why else ""))

    counts = {s: sum(r["status"] == s for r in results) for s in ("PASS", "FAIL", "ERROR")}
    print(f"\n{counts['PASS']}/{len(results)} passed, {counts['FAIL']} failed, {counts['ERROR']} errors")

    out_dir = HERE / "results"
    out_dir.mkdir(exist_ok=True)
    out = out_dir / f"{datetime.now():%Y%m%d-%H%M%S}.json"
    out.write_text(json.dumps(results, indent=2))
    print(f"Answers saved to {out}")
    sys.exit(0 if counts["PASS"] == len(results) else 1)


if __name__ == "__main__":
    main()
