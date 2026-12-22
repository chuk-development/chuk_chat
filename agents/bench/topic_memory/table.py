"""The Markdown view of a result, and the comparison of two results."""

from __future__ import annotations

from typing import Any

from .runner import METRICS
from .stats import sign_test


def _share(row: dict, bad: bool) -> str:
    value, low, high = row["value"], row["low"], row["high"]
    if bad:
        value, low, high = 1 - value, 1 - high, 1 - low
    return f"{value:.1%} | {low:.0%} to {high:.0%} | {row['n']} | {row['cases']}"


def markdown(result: dict[str, Any], old: dict[str, Any] | None = None) -> str:
    meta, per = result["meta"], result["per_source"]
    status = ", ".join(f"{v} {k}" for k, v in result["status"].items())
    lines = [
        f"# {meta['memory']} on {meta['split']}", "",
        f"Model `{meta['model']}`, cases: {status}. Cost at most {meta['cost_eur']:.3f} EUR "
        f"(limit {meta['max_cost']:.2f}). Memory errors: {result['errors']}.", "",
        f"Per source: {per.get('requests_mean', 0):.1f} requests, {per['tokens_mean']:.0f} tokens, {per['seconds_median']:.2f} s median, "
        f"{per['seconds_mean']:.2f} s mean, {per['sources']} sources.", "",
        "| Metric | Value | 95 % interval | Items | Cases |", "|---|---|---|---|---|",
    ]
    for metric, label, bad in METRICS:
        if metric in result["metrics"]:
            lines.append(f"| {label} | {_share(result['metrics'][metric], bad)} |")
    lines += ["", "| Category | Cases | Recall@8 | Decision | Duplicate | Stale | Lost | Answer |", "|---|---|---|---|---|---|---|---|"]
    for category, row in result["by_category"].items():
        cells = []
        for metric, bad in (("lookup@8", False), ("decision", False), ("not_doubled", True), ("not_stale", True), ("kept", True), ("answer", False)):
            m = row.get(metric)
            cells.append("-" if m is None else f"{m['n'] - m['ok'] if bad else m['ok']}/{m['n']}")
        lines.append(f"| {category} | {row['cases']} | " + " | ".join(cells) + " |")
    if result["meta"]["split"] != "long":
        lines += ["", "One category has few cases. Read its row as a hint, not as a score."]
    if old:
        lines += ["", *compare(old, result)]
    return "\n".join(lines) + "\n"


def compare(old: dict[str, Any], new: dict[str, Any]) -> list[str]:
    lines = [
        f"## Against `{old['meta']['memory']}` / `{old['meta']['model']}` ({old['meta']['started']})", "",
        "| Metric | Cases better | Cases worse | p | Reading |", "|---|---|---|---|---|",
    ]
    for metric, label, _ in METRICS:
        a, b = old["items"].get(metric), new["items"].get(metric)
        if not a or not b or not a.keys() & b.keys():
            continue
        test = sign_test(a, b)
        reading = "no clear difference" if test["p"] >= 0.05 else ("better" if test["better"] > test["worse"] else "worse")
        lines.append(f"| {label} | {test['better']} | {test['worse']} | {test['p']:.3f} | {reading} |")
    return [*lines, "", "Many metrics are tested at once: about one in twenty is below 0.05 by chance."]
