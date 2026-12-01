def build_report(jobs, limit=None):
    passed = sum(state == "passed" for _, state in jobs)
    failed = [job for job, state in jobs if state == "failed"]
    if limit is not None:
        failed = failed[:limit]
    return {"passed": passed, "failed": failed, "label": "build report"}
