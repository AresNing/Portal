"""Portable phase 0 fixtures and measurement arithmetic. Never opens a capture device."""
import argparse
from collections import Counter, defaultdict
from itertools import product
import json
from math import ceil, isfinite
from statistics import median
import sys

BASE = "323bd180e0f1917c5c6948f1689bbb5d00aa28b8"
STATES = ("open", "dock", "freeze", "hide", "openwatch", "dockwatch")
SOURCES = ("same", "regions", "windows", "apps")
CONTENT = ("static", "moving", "video")


def cards(count, source, width, state):
    for i in range(count):
        window = i if source in ("windows", "apps") else 0
        region = i if source == "regions" else 0
        x = (width - 240) * (region % 5) // 4
        y = (width // 2 - 120) * (region // 5) // 3
        mode = ("open", "dockwatch", "preview", "hide", "freeze")[i % 5] if state == "mixed" else state
        yield dict(card=i, app=window if source == "apps" else 0, window=window,
                   rect=[x, y, 240, 120], mode=mode, watch=mode.endswith("watch"))


def matrix():
    cases = product((1, 5, 10, 20), SOURCES, (560, 1280), CONTENT, STATES)
    extra = product((20,), SOURCES, (560,), ("moving",),
                    ("return", "offpage", "mixed", "restore", "wake", "retry", "pressure"))
    for n, source, width, content, state in (*cases, *extra):
        layout = list(cards(n, source, width, state))
        yield dict(case=f"{n}-{source}-{width}-{content}-{state}", size=[width, width // 2],
                   content=content, state=state, cards=layout,
                   sources=sorted({(c["app"], c["window"]) for c in layout}),
                   phases=["startup", "grace", "settle", "steady", "cleanup"],
                   grace_ms=1000, steady_ms=30000)


def schedule():
    for case in matrix():
        for trial in range(3):
            order = ("baseline", "candidate")
            for build in (order[::-1] if trial % 2 else order):
                for idle in (True, False):
                    yield dict(case, baseline=BASE, trial=trial+1, build=build,
                               idle=idle, cards=[] if idle else case["cards"])


def distribution(values):
    """One entry per trigger. Missing completions sort after every finite value."""
    done = sorted(v for v in values if v is not None)
    def rank(p):
        i = ceil(p * len(values))
        return done[i-1] if 0 < i <= len(done) else None
    return dict(n=len(values), failed=len(values)-len(done),
                success=len(done)/len(values) if values else None,
                p50=rank(.5), p95=rank(.95), maximum=rank(1))


def latency(batches, count):
    # One batch contains one duration (or null) per requested card, in card order.
    if not batches or count < 1 or any(len(b) != count for b in batches):
        raise ValueError("empty batch or missing card slot")
    if any(v is not None and (not isfinite(v) or v < 0) for b in batches for v in b):
        raise ValueError("bad latency")
    return dict(first=distribution([min((x for x in b if x is not None), default=None)
                                    for b in batches]),
                last=distribution([None if None in b else max(b) for b in batches]),
                cards=[distribution(column) for column in zip(*batches)])


def resources(rows):
    # t_ms, cumulative Portal CPU seconds, cumulative WindowServer CPU seconds,
    # RSS bytes, physical footprint bytes, cache bytes, source bytes, WS RSS bytes, GPU %
    if len(rows) < 2 or any(len(r) != 9 or any(not isfinite(v) or v < 0 for v in r)
                            or r[-1] > 100 for r in rows):
        raise ValueError("bad resource sample")
    def cpu(a, b, i):
        if b[0] <= a[0] or b[i] < a[i]:
            raise ValueError("invalid clock or counter reset")
        return 100000 * (b[i]-a[i]) / (b[0]-a[0])
    result = dict(duration_ms=rows[-1][0]-rows[0][0])
    for i, name in enumerate(("portal", "ws"), 1):
        result[name+"_cpu"] = cpu(rows[0], rows[-1], i)
        result[name+"_peak_cpu"] = max(cpu(a, b, i) for a, b in zip(rows, rows[1:]))
    for i, name in enumerate(("rss", "footprint", "cache", "source", "ws_rss", "gpu"), 3):
        result[name+"_peak"] = max(row[i] for row in rows)
    return result


def compare(rounds, noise):
    net = defaultdict(list)
    if len(rounds) < 3 or not isfinite(noise) or noise < 0:
        raise ValueError("need three paired rounds and a noise floor")
    for trial in rounds:
        for build in ("baseline", "candidate"):
            idle, load = map(resources, trial[build])
            if min(idle["duration_ms"], load["duration_ms"]) < 30000:
                raise ValueError("short steady window")
            net[build].append(load["portal_cpu"] - idle["portal_cpu"])
    old, new = median(net["baseline"]), median(net["candidate"])
    return dict(net_cpu=net, baseline=old, candidate=new,
                reduction=None if old <= noise else 1-new/old)


def marker(window, rect, sequence):
    # Synthetic coordinate pattern sampled at opposite corners, plus a content serial.
    x, y, w, h = rect
    def rgb(u, v):
        return [window, u % 251, v % 251]
    return [rgb(x, y), rgb(x+w-1, y+h-1), sequence]


def check_frame(card, observed_card, observed_marker, serial):
    if observed_card != card["card"]:
        return "wrong-card"
    if observed_marker != marker(card["window"], card["rect"], serial):
        return "wrong-image"
    return None


def replay(events):
    """Audit observations, including effects of callbacks. Never simulate Portal output."""
    if not events:
        raise ValueError("empty trace")
    now = -1
    received = committed = visible = None
    serial = epoch = alerts = deliveries = 0
    allowed = True
    hidden = frozen = watching = False
    due = None
    errors = []
    for t, op, *args in events:
        if not isfinite(t) or t < 0 or t < now:
            raise ValueError("time reversed")
        now = t
        if op == "deadline":
            if due is not None and t >= due:
                errors.append("missed-alert")
        elif op == "source":
            serial = args[0]
        elif op == "hide":
            hidden = True
        elif op == "freeze":
            frozen = True
            watching, due = False, None
        elif op == "watch":
            watching = True
        elif op == "changed" and watching and allowed:
            if due is None:
                due = t + 350
        elif op == "fallback":
            due = None
        elif op in ("pause", "missing", "closed", "revoke", "timeout", "sleep"):
            allowed, due = False, None
            epoch += 1
            if op in ("revoke", "closed"):
                received = committed = None
                watching = False
        elif op == "verified":
            allowed = True
        elif op == "callback":
            # Arrival alone is harmless, only externally observed writes count.
            continue
        elif op in ("receive", "commit", "cache", "alert", "stop"):
            generation, seq = args
            if not allowed or generation != epoch:
                errors.append("invalid-effect")
            elif op == "stop":
                errors.append("current-stream-stopped")
            elif seq != serial:
                errors.append("wrong-image")
            elif op == "receive":
                received = seq
                deliveries += int(hidden or frozen)
            elif op == "commit":
                if frozen or received != seq:
                    errors.append("invalid-commit")
                committed = seq
            elif op == "alert":
                if due is None or t < due or not watching:
                    errors.append("invalid-alert")
                watching, due = False, None
                alerts += 1
        elif op == "visible":
            visible = t
            hidden = False
            if not allowed or committed != serial or args[0] != committed:
                errors.append("wrong-visible")
        elif op == "instance":
            if args[0] != args[1]:  # same PID, distinct application instances
                allowed = False
        else:
            raise ValueError(op)
    return dict(errors=errors, received=received, committed=committed, visible_ms=visible,
                alerts=alerts, background_deliveries=deliveries)


def fixtures():
    start = [(0, "source", 1), (5, "receive", 0, 1), (7, "commit", 0, 1), (9, "visible", 1)]
    change = start + [(10, "hide"), (15, "source", 2), (20, "receive", 0, 2)]
    for path in ("reveal", "selection"):
        yield path, change + [(1005, "commit", 0, 2), (1010, "visible", 2)], [], 0
        yield path+"-stale", change + [(1010, "visible", 1)], ["wrong-visible"], 0
    watch = start + [(10, "watch"), (11, "hide"), (12, "source", 2),
                     (18, "receive", 0, 2), (20, "changed")]
    alert = [(370, "alert", 0, 2), (371, "commit", 0, 2), (372, "visible", 2)]
    yield "static-alert", watch + alert, [], 1
    yield "alert-stale", watch + alert[:1] + [(372, "visible", 1)], ["wrong-visible"], 1
    yield "missed", watch + [(500, "deadline")], ["missed-alert"], 0
    yield "flash", watch + [(369, "fallback"), alert[0]], ["invalid-alert"], 1
    yield "duplicate", watch + alert + [(400, "alert", 0, 2)], ["invalid-alert"], 2
    resumed = watch + [(320, "pause"), (400, "verified"), (410, "receive", 1, 2), (411, "changed")]
    yield "resume", resumed + [(761, "alert", 1, 2)], [], 1
    yield "early", resumed + [(760, "alert", 1, 2)], ["invalid-alert"], 1
    yield "pid-reuse", start + [(10, "instance", 1, 2), (11, "receive", 0, 1)], ["invalid-effect"], 0
    for op in ("missing", "closed", "timeout", "sleep", "revoke"):
        invalid = watch + [(320, op), (400, "callback", 0)]
        yield op, invalid, [], 0
        for effect in ("commit", "cache", "alert", "stop"):
            yield op+"-"+effect, invalid + [(401, effect, 0, 2)], ["invalid-effect"], 0
    yield "wrong-serial", change + [(50, "commit", 0, 1)], ["wrong-image"], 0
    yield "old-stop-after-resume", resumed + [(425, "stop", 0, 2)], ["invalid-effect"], 0
    yield "late-after-restore", watch + [(320, "revoke"), (400, "verified"),
                                         (410, "commit", 0, 2)], ["invalid-effect"], 0
    frozen = start + [(10, "freeze"), (11, "source", 2), (12, "receive", 0, 2)]
    yield "legacy-freeze-delivery", frozen, [], 0
    yield "freeze-replaced", frozen + [(13, "commit", 0, 2)], ["invalid-commit"], 0
    yield "revoked-frozen", frozen + [(14, "revoke"), (15, "visible", 1)], ["wrong-visible"], 0


def phase(t, action, stable, cleanup):
    if stable < action + 1000 or cleanup < stable + 30000:
        raise ValueError("overlapping windows")
    if t < action:
        return "startup"
    if t < action + 1000:
        return "grace"
    if t < stable:
        return "settle"
    return "steady" if t < cleanup else "cleanup"


def checks():
    for name, events, errors, alerts in fixtures():
        result = replay(events)
        ok = result["errors"] == errors and result["alerts"] == alerts
        if name == "legacy-freeze-delivery":
            ok &= result["background_deliveries"] == 1 and result["committed"] == 1
        yield name, ok, dict(events=events, observed=result, expected_errors=errors)

    for case in matrix():
        layout = case["cards"]
        images = [marker(c["window"], c["rect"], 1) for c in layout]
        unique = len({json.dumps(image) for image in images})
        ok = unique == (1 if "-same-" in case["case"] else len(layout))
        for card, image in zip(layout, images):
            x, y, w, h = card["rect"]
            ok &= x+w <= case["size"][0] and y+h <= case["size"][1]
            ok &= image != marker(card["window"], card["rect"], 2)
        yield case["case"], ok, dict(layout=layout, markers=images)

    for source in SOURCES:
        a, b = cards(2, source, 560, "open")
        correct = marker(a["window"], a["rect"], 1)
        swapped = marker(b["window"], b["rect"], 1)
        errors = [check_frame(a, 0, correct, 1), check_frame(a, 1, swapped, 1),
                  check_frame(a, 0, correct, 2), check_frame(a, 0, swapped, 1)]
        expected = [None, "wrong-card", "wrong-image", None if source == "same" else "wrong-image"]
        yield "swap-"+source, errors == expected, dict(observed=errors, expected=expected)

    times = [99, 100, 350, 600, 1000, 1099, 1100, 1200, 31200]
    phases = [phase(t, 100, 1200, 31200) for t in times]
    yield "clock", phases == ["startup"] + ["grace"]*5 + ["settle", "steady", "cleanup"], phases
    batches = [[i, i+10] for i in range(1, 96)] + [[96, None]]*5
    stats = latency(batches, 2)
    yield "batch", (stats["last"]["p95"] == 105 and stats["last"]["maximum"] is None
                    and stats["first"]["n"] == 100 and stats["last"]["failed"] == 5
                    and latency(batches[:-6]+[[1, None]]*6, 2)["last"]["p95"] is None), stats
    def samples(cpu):
        return [[0]*9, [100, .1, .01, 1, 2, 3, 4, 5, 6], [30000, cpu, 3, 0, 0, 0, 0, 0, 0]]
    pairs = [dict(baseline=[samples(3), samples(9)], candidate=[samples(3), samples(n)])
             for n in (6, 30, 6)]
    summary = compare(pairs, 1)
    yield "net", summary["reduction"] == .5 and compare(pairs, 20)["reduction"] is None, summary
    sample = resources(samples(9))
    yield "peaks", sample["portal_peak_cpu"] == 100 and sample["ws_cpu"] == 10, sample
    for label, bad in (("reset", samples(0)), ("empty", []), ("clock-repeat", [[0]*9]*2)):
        try:
            resources(bad)
        except ValueError as exc:
            yield label, True, str(exc)
        else:
            yield label, False, bad


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["matrix", "check", "analyze"])
    parser.add_argument("--raw", help="new JSONL file for check details")
    args = parser.parse_args()
    if args.raw and args.command != "check":
        parser.error("--raw requires check")
    if args.command == "matrix":
        for row in schedule():
            print(json.dumps(row))
        return 0
    if args.command == "analyze":
        failed = number = 0
        for number, line in enumerate(sys.stdin, 1):
            try:
                row = json.loads(line)
                kind = row["kind"]
                if kind == "latency":
                    result = latency(row["batches"], row["count"])
                elif kind == "resources":
                    result = resources(row["rows"])
                elif kind == "compare":
                    result = compare(row["rounds"], row["noise"])
                elif kind == "phase":
                    result = [phase(t, row["action"], row["stable"], row["cleanup"])
                              for t in row["times"]]
                elif kind == "frame":
                    error = check_frame(row["card"], row["observed_card"], row["marker"], row["serial"])
                    result = dict(error=error)
                    failed += bool(error)
                elif kind == "events":
                    result = replay(row["events"])
                    failed += bool(result["errors"])
                else:
                    raise ValueError("unknown kind")
                print(json.dumps(dict(line=number, result=result), allow_nan=False))
            except (TypeError, KeyError, ValueError, IndexError) as exc:
                failed += 1
                print(json.dumps(dict(line=number, error=str(exc))))
        return int(bool(failed) or not number)
    counts = Counter(passed=0, failed=0)
    raw = open(args.raw, "x", encoding="utf-8") if args.raw else None
    try:
        for name, ok, details in checks():
            counts["passed" if ok else "failed"] += 1
            record = dict(name=name, passed=ok, details=details)
            if raw:
                print(json.dumps(record), file=raw)
            if not ok:
                print(json.dumps(record), file=sys.stderr)
    finally:
        if raw:
            raw.close()
    print(json.dumps(dict(scope="synthetic checks only", **counts,
                          untested=["Portal", "ScreenCaptureKit", "WindowServer", "GPU",
                                    "native resources and latency", "macOS UI"])))
    return int(bool(counts["failed"]))


if __name__ == "__main__":
    sys.exit(main())
