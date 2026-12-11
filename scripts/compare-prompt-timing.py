"""Compare retrospective candidate rankings on randomly sampled reading probes."""

import argparse
import json
import math
from datetime import datetime
from pathlib import Path
from statistics import fmean, pstdev


def date(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def rows(path):
    data = json.loads(path.read_text(encoding="utf-8"))
    if data.get("schemaVersion") != 1:
        raise ValueError(f"Unsupported export in {path}")
    history = {session["id"]: session for session in data["sessions"]}
    records = []
    for session in sorted(history.values(), key=lambda item: date(item["createdAt"])):
        if session.get("smoke") or session["device"] != "watch":
            continue
        probes = []
        for probe in session["probes"]:
            if not probe.get("deliveredAt"):
                continue
            delivery = date(probe["deliveredAt"])
            motion = probe.get("motion") or {}
            motion_values = None
            if (motion.get("coverage", 0) >= 0.75
                    and motion.get("meanAccelerationG") is not None
                    and motion.get("activeFraction") is not None):
                motion_values = (motion["meanAccelerationG"], motion["activeFraction"])
            heart = [s["value"] for s in probe.get("heartRate", [])
                     if date(s["end"]) <= delivery and date(s["retrievedAt"]) <= delivery]
            answer = probe.get("answer")
            if not probe.get("answeredAt") or not 0 <= (date(probe["answeredAt"]) - delivery).total_seconds() <= 120:
                answer = None
            probes.append({
                "minute": probe["offsetSeconds"] / 60,
                "motion": motion_values,
                "heart": fmean(heart) if heart else None,
                "answer": answer,
                "interruption": probe.get("unhelpfulInterruption") if answer is not None else None,
            })
        records.append(probes)
    return records


def gather(paths):
    training, test = [], {}
    pooled_count = 0
    for path in paths:
        sessions = rows(path)
        if len(sessions) < 2:
            continue
        cutoff = min(len(sessions) - 1, max(1, int(len(sessions) * 0.7)))
        early = [probe for session in sessions[:cutoff] for probe in session]
        late = [probe for session in sessions[cutoff:] for probe in session]
        early_heart = [probe["heart"] for probe in early if probe["heart"] is not None]
        personal_baseline = fmean(early_heart) if early_heart else None
        for probe in early + late:
            probe["heart_delta"] = (probe["heart"] - personal_baseline
                                    if personal_baseline is not None and probe["heart"] is not None else None)
        training.extend(early)
        test[path.name] = late
        pooled_count += len(late)
    return training, test, pooled_count


def rate(rows, field, target, weights=None):
    weights = weights if weights is not None else [1] * len(rows)
    observed = [(row[field], weight) for row, weight in zip(rows, weights) if row[field] is not None]
    total = sum(weight for _, weight in observed)
    return sum(weight for value, weight in observed if value == target) / total if total else None


def fit(training, features):
    valid = [row for row in training if row["answer"] in ("onTask", "wandered")]
    if len({row["answer"] for row in valid}) < 2:
        return None
    X = [features(row) for row in valid]
    columns = list(zip(*X))
    means = [fmean(c) for c in columns]
    scales = [pstdev(c) or 1.0 for c in columns]

    def normalize(row):
        return [1.0] + [(x - m) / s for x, m, s in zip(features(row), means, scales)]

    coefficients = [0.0] * (len(means) + 1)
    labeled = [(normalize(row), row["answer"] == "wandered") for row in valid]
    for _ in range(250):
        gradient = [0.0] * len(coefficients)
        for x, y in labeled:
            z = sum(a * b for a, b in zip(x, coefficients))
            prediction = 1 / (1 + math.exp(-max(-40, min(40, z))))
            for idx, value in enumerate(x):
                gradient[idx] += (prediction - y) * value
        for idx, value in enumerate(gradient):
            coefficients[idx] -= 0.15 * (value / len(labeled) + (0.03 * coefficients[idx] if idx else 0))

    return lambda row: sum(a * b for a, b in zip(normalize(row), coefficients))


def evaluate(scoring, groups):
    baseline, weights, selected = [], [], []
    for group in groups:
        if len(group) < 2:
            continue
        budget = len(group) // 2
        baseline.extend(group)
        weights.extend([budget / len(group)] * len(group))
        selected.extend(sorted(group, key=scoring, reverse=True)[:budget])
    if not selected:
        return {"status": "insufficient held-out data"}
    a = rate(baseline, "answer", "wandered", weights)
    b = rate(selected, "answer", "wandered")
    x = rate(baseline, "interruption", True, weights)
    y = rate(selected, "interruption", True)
    return {
        "random_pool": len(baseline), "same_budget_per_arm": len(selected),
        "random_wandered_per_answer": a, "candidate_wandered_per_answer": b,
        "random_unhelpful_per_rating": x, "candidate_unhelpful_per_rating": y,
        "random_answers": sum(row["answer"] is not None for row in baseline),
        "candidate_answers": sum(row["answer"] is not None for row in selected),
        "random_interruption_ratings": sum(row["interruption"] is not None for row in baseline),
        "candidate_interruption_ratings": sum(row["interruption"] is not None for row in selected),
        "shadow_threshold_estimate": None if None in (a, b, x, y) else b - a >= 0.10 and y <= x,
    }


def compare(training, test, with_health):
    def compatible(row):
        return row["motion"] is not None and (not with_health or row["heart_delta"] is not None)

    sample = [row for row in training if compatible(row)]
    groups = [[row for row in group if compatible(row)] for group in test.values()]
    features = {
        "elapsed_only": lambda row: (row["minute"],),
        "with_motion": lambda row: (row["minute"], *row["motion"]),
    }
    if with_health:
        features["with_motion_and_heart"] = lambda row: (row["minute"], *row["motion"], row["heart_delta"])
    results = {}
    for name, mapping in features.items():
        score = fit(sample, mapping)
        results[name] = evaluate(score, groups) if score else {"status": "not enough training labels"}
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("exports", type=Path, nargs="+", help="Use one latest JSON export per participant.")
    args = parser.parse_args()
    if len({path.name for path in args.exports}) != len(args.exports):
        parser.error("Use distinct export filenames for each participant.")
    training, test, count = gather(args.exports)
    print(json.dumps({
        "participants_with_multiple_sessions": len(test), "delivered_holdout_probes": count,
        "motion_comparison": compare(training, test, with_health=False),
        "prearrival_heart_comparison": compare(training, test, with_health=True),
        "scope": "Retrospective rankings on sampled moments. Run a prospective equal-budget trial before enabling automatic timing.",
    }, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
