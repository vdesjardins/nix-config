"""Report local CUPS printer status and queued jobs as structured JSON."""

from __future__ import annotations

import json
import sys
from typing import Any
from urllib.parse import unquote, urlparse

import cups

PRINTER_STATES = {3: "Idle", 4: "Printing", 5: "Stopped"}
JOB_STATES = {
    3: "Pending",
    4: "Held",
    5: "Printing",
    6: "Stopped",
    7: "Cancelled",
    8: "Aborted",
    9: "Completed",
}


def query_status(printer: str = "", connection: Any | None = None) -> dict[str, Any]:
    """Query local CUPS queue status without submitting print jobs."""
    conn = (
        connection
        if connection is not None
        else cups.Connection(host="localhost", port=631)
    )
    target = printer or conn.getDefault()
    if not target:
        raise RuntimeError("No default printer configured")

    attributes = conn.getPrinterAttributes(target)
    state = attributes.get("printer-state", 3)
    all_jobs = conn.getJobs(
        which_jobs="not-completed",
        my_jobs=True,
        requested_attributes=["job-name", "job-state", "job-printer-uri"],
    )
    filtered_jobs = {
        job_id: job
        for job_id, job in all_jobs.items()
        if unquote(urlparse(job.get("job-printer-uri", "")).path).rsplit("/", 1)[-1]
        == target
    }

    accepting = bool(attributes.get("printer-is-accepting-jobs", True))
    state_label = PRINTER_STATES.get(state, "Unknown")
    status_class = "stopped" if state == 5 or not accepting else "idle"
    if status_class != "stopped":
        status_class = (
            "printing" if state == 4 else "pending" if filtered_jobs else "idle"
        )

    reasons = attributes.get("printer-state-reasons", [])
    if isinstance(reasons, str):
        reasons = [reasons]
    reasons = [str(r) for r in reasons if r and r != "none"]

    message = str(attributes.get("printer-state-message", "") or "")
    jobs_list = [
        {
            "id": int(job_id),
            "title": str(job.get("job-name", "Untitled")),
            "state": JOB_STATES.get(job.get("job-state"), "Unknown"),
        }
        for job_id, job in sorted(filtered_jobs.items())
    ]

    if status_class == "stopped":
        text = f"{len(jobs_list)}!" if jobs_list else "!"
    else:
        text = str(len(jobs_list))

    return {
        "available": True,
        "printer": target,
        "state": state_label,
        "statusClass": status_class,
        "accepting": accepting,
        "jobCount": len(jobs_list),
        "jobs": jobs_list,
        "reasons": reasons,
        "message": message,
        "text": text,
        "error": "",
    }


def main(argv: list[str] | None = None) -> int:
    args = argv if argv is not None else sys.argv[1:]
    printer_name = args[0] if args else ""
    try:
        result = query_status(printer_name)
    except (cups.IPPError, RuntimeError, OSError) as error:
        result = {
            "available": False,
            "printer": printer_name,
            "state": "Unavailable",
            "statusClass": "unavailable",
            "accepting": False,
            "jobCount": 0,
            "jobs": [],
            "reasons": [],
            "message": "",
            "text": "--",
            "error": str(error),
        }
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
