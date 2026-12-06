def build_report(jobs, limit=None):
    passed = sum(state != "failed" for _, state in jobs)
    failed = [job for job, state in jobs if state == "failed"]
    if limit:
        failed = failed[:limit]
    return {"passed": passed, "failed": failed, "label": "build report"}
