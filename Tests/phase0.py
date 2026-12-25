"""Phase 0 only. The legacy benchmark still uses perf.py and Perf.swift."""
import argparse
import csv
from contextlib import ExitStack
import json
from pathlib import Path
import os
import platform
import re
import selectors
import subprocess as sp
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import mirror_baseline as baseline


def instrument(source):
    hooks = [
        ("      add(card)", "      phaseRegister(card)"),
        ("    last = frame", "    phaseObserve(self, frame, false)"),
        ("    image.image = NSImage(cgImage: frame, size: .zero)", "    phaseObserve(self, frame, true)"),
        ("    if pending == nil {", '      phaseEvent(self, "candidate")'),
        ("        guard let self, self.watcher != nil else { return }", '        phaseEvent(self, "timer")'),
        ("    status.stringValue = \"●   \" + text\n    w.orderFrontRegardless()", '    phaseEvent(self, "front")'),
    ]
    for anchor, hook in hooks:
        if source.count(anchor) != 1:
            raise ValueError("review test hook: " + anchor)
        source = source.replace(anchor, anchor + "\n" + hook)
    return source


def layout(case):
    # Window ids are dense within a case. Repeated identical crops share a marker.
    windows = [[] for _ in case["sources"]]
    targets = []
    for c in case["cards"]:
        w = c["window"]
        x, y, _, _ = c["rect"]
        mark = [x, y, w if len(windows) > 1 else (c["card"] if x or y else 0)]
        if mark not in windows[w]:
            windows[w].append(mark)
        targets.append(dict(window=w, rect=c["rect"], code=64 + 2*mark[2], mode=c["mode"]))
    return windows, targets


def history():
    with open("Tests/2026-12-22.csv", newline="") as data:
        rows = list(csv.DictReader(data))
    groups = {}
    for row in rows:
        key = "-".join(row[k] for k in ("n", "sources", "width", "mode", "motion"))
        if "watch" in row["mode"]:
            batch = [None if v == "-1" else int(v) for v in row["alertsMs"].split(",")]
            groups.setdefault(key, []).append(batch)
    return dict(scope="historical only", rows=len(rows),
                alerts={k: baseline.latency(v, int(k.split("-")[0])) for k, v in groups.items()},
                short_windows=sum(float(r["sec"]) < 30 for r in rows))


def verify():
    instrument(Path("main.swift").read_text())
    verify_summary()
    cases = 0
    for case in baseline.matrix():
        windows, targets = layout(case)
        for marks in windows:
            for x, y, code in marks:
                if not 0 <= code < 32 or any(
                    abs(a-x) < 56 and abs(b-y) < 8 for a, b, _ in marks if (a, b) != (x, y)
                ):
                    raise ValueError(case["case"])
        for target in targets:
            x, y = target["rect"][:2]
            if [x, y, (target["code"]-64)//2] not in windows[target["window"]]:
                raise ValueError("missing marker")
        cases += 1
    old = history()
    if old["rows"] != 39 or old["alerts"]["20-1-560-dockwatch-moving"]["last"]["maximum"] != 878:
        raise ValueError("historical import")
    print(json.dumps(dict(layouts=cases, hook_anchors="ok", summary_checks="ok", historical_rows=old["rows"],
                          native="untested")))


def build(root):
    app = root / "PortalTest.app"
    directory = app / "Contents/MacOS"
    directory.mkdir(parents=True)
    (app / "Contents/Info.plist").write_bytes(Path("Tests/Fixture.plist").read_bytes())
    flags = ["swiftc", "-swift-version", "5", "-target", "arm64-apple-macosx14.0", "-O"]
    sp.run(flags + ["Tests/Phase0Source.swift", "-o", directory / "PortalTest"], check=True)
    sp.run(["codesign", "-f", "-s", "-", app], check=True)
    main = root / "main.swift"
    main.write_text(instrument(Path("main.swift").read_text()))
    sp.run(flags + ["-D", "CAPTURE_E2E", main, "MirrorCore.swift", "CaptureHub.swift", "Panels.swift", "Library.swift",
                    "Preferences.swift", "Localization.swift", "Tests/Phase0.swift",
                    "-o", root / "bench"], check=True)


def cpu_seconds(value):
    total = 0
    for part in value.split(":"):
        total = total * 60 + float(part)
    return total


def sample(pid, ws):
    start = time.monotonic()
    lines = sp.check_output(["ps", "-p", f"{pid},{ws}", "-o", "pid=,time=,rss="],
                            text=True, timeout=2)
    processes = {int(p): (cpu_seconds(t), int(r)*1024)
                 for p, t, r in (line.split() for line in lines.splitlines())}
    end = time.monotonic()
    raw = sp.check_output(["ioreg", "-r", "-c", "AGXAccelerator"], timeout=2)
    gpu = re.search(rb'"Device Utilization %"\s*=\s*(\d+)', raw)
    return dict(t=(start+end)/2, span=end-start, portal=processes[pid], ws=processes[ws],
                gpu=int(gpu[1]) if gpu else None, gpu_t=time.monotonic())


def summarize(events, samples, targets):
    bounds = {e["event"]: e["t"] for e in events if e["card"] == -1}
    phases = {}
    for begin, end in [("startup", "grace"), ("grace", "settle"), ("settle", "steady"),
                       ("steady", "endSteady"), ("cleanup", "done")]:
        a, b = bounds[begin], bounds[end]
        if b < a or b-a < {"grace": 1, "steady": 30}.get(begin, 0):
            raise ValueError("invalid duration: " + begin)
        rows = [r for r in samples if a <= r["t"]-r["span"]/2 and r["t"]+r["span"]/2 <= b]
        stats = dict(duration=b-a, samples=len(rows))
        phases[begin] = stats
        if len(rows) < 2:
            stats["status"] = "untested"
            continue
        stats["sample_seconds"] = rows[-1]["t"]-rows[0]["t"]
        for key in ("portal", "ws"):
            def rate(x, y):
                if y[key][0] < x[key][0] or y["t"] <= x["t"]:
                    raise ValueError("bad sample")
                return 100*(y[key][0]-x[key][0])/(y["t"]-x["t"])
            stats[key+"_cpu"] = rate(rows[0], rows[-1])
            stats[key+"_peak_cpu"] = max(rate(x, y) for x, y in zip(rows, rows[1:]))
            stats[key+"_peak_rss"] = max(r[key][1] for r in rows)
        gpu = [r["gpu"] for r in samples if a <= r["gpu_t"] < b and r["gpu"] is not None]
        stats["gpu_peak"] = max(gpu, default=None)
    cards = []
    for i, target in enumerate(targets):
        log = [e for e in events if e["card"] == i]
        first = next(e for e in log if e["event"] == "commit")
        if first["value"] != target["code"]:
            raise ValueError("wrong first frame")
        card = dict(first_ms=1000*(first["t"]-bounds["startup"]))
        if target["mode"].endswith("watch"):
            front = next(e["t"] for e in log if e["event"] == "front")
            ready = next(e["t"] for e in log if e["event"] == "commit"
                         and e["value"] == target["code"]+1)
            card["alert_ms"] = 1000*(max(front, ready)-bounds["light"])
            card["stale_at_front"] = ready > front
        cards.append(card)
    return dict(phases=phases, cards=cards,
                unmeasured=["physical footprint", "cache bytes", "source buffers",
                            "display presentation", "capture callback before crop"])


def verify_summary():
    # Exercise the same reducer as native, including an intentionally late commit.
    times = dict(startup=0, grace=1, settle=2, steady=2.25, endSteady=32.75,
                 light=33, cleanup=34, done=35)
    events = [dict(t=t, event=op, card=-1) for op, t in times.items()]
    events += [dict(t=.4, card=0, event="commit", value=64),
               dict(t=33.4, card=0, event="front"),
               dict(t=33.5, card=0, event="commit", value=65)]
    rows = [dict(t=t, span=.01, gpu_t=t, gpu=17, portal=(t/4, 1024), ws=(t/8, 2048))
            for t in (2.2, 2.4, 32.6, 32.8)]
    targets = [dict(mode="dockwatch", code=64)]
    report = summarize(events, rows, targets)
    steady = report["phases"]["steady"]
    if (steady["samples"] != 2 or steady["portal_cpu"] != 25 or steady["ws_cpu"] != 12.5
            or report["phases"]["cleanup"].get("status") != "untested"
            or report["cards"] != [dict(first_ms=400, alert_ms=500, stale_at_front=True)]):
        raise ValueError("native trace reducer")
    for broken in (rows[::-1], [rows[1], dict(rows[2], portal=(0, 1024))]):
        try:
            summarize(events, broken, targets)
        except ValueError:
            continue
        raise ValueError("invalid samples accepted")


def read_fixture(src):
    with selectors.DefaultSelector() as selector:
        selector.register(src.stdout, selectors.EVENT_READ)
        if not selector.select(10):
            raise TimeoutError("fixture")
        return src.stdout.readline().strip()


def measure(root, case, args):
    windows, targets = layout(case)
    if args.idle:
        targets = []
    width = str(case["size"][0])
    ws = int(sp.check_output(["pgrep", "-x", "WindowServer"]).split()[0])
    events, samples, errors = [], [], []
    with ExitStack() as stack:
        sources = []
        mapping = {}
        for app in sorted({a for a, _ in case["sources"]}):
            ids = [w for a, w in case["sources"] if a == app]
            src = stack.enter_context(sp.Popen(
                [root/"PortalTest.app/Contents/MacOS/PortalTest", width, case["content"],
                 json.dumps([windows[w] for w in ids])], stdin=sp.PIPE, stdout=sp.PIPE, text=True))
            sources.append(src)
            for w, number in zip(ids, read_fixture(src).split(","), strict=True):
                mapping[w] = (src.pid, int(number))
        for t in targets:
            t["pid"], t["window"] = mapping[t["window"]]
        proc = stack.enter_context(sp.Popen([root/"bench", width, json.dumps(targets), args.counters],
                                            stdout=sp.PIPE, text=True))
        stop = threading.Event()

        def collect():
            while not stop.is_set():
                try:
                    row = sample(proc.pid, ws)
                    samples.append(row)
                    print(json.dumps(dict(sample=row)), flush=True)
                except (KeyError, sp.SubprocessError, ValueError, OSError) as exc:
                    if proc.poll() is None and not stop.is_set():
                        errors.append(type(exc).__name__)
                stop.wait(.05)

        timer = threading.Timer(100, proc.kill)
        worker = threading.Thread(target=collect)
        timer.start()
        worker.start()
        try:
            for line in proc.stdout:
                if not line.startswith("P0 "):
                    continue
                _, t, name, card, value = line.split()
                event = dict(t=float(t), event=name, card=int(card), value=int(value))
                events.append(event)
                print(json.dumps(event), flush=True)
                if name == "light":
                    for src in sources:
                        src.stdin.write("light\n")
                        src.stdin.flush()
                    for i, src in enumerate(sources):
                        print(json.dumps(dict(app=i, source_draw=float(read_fixture(src)))), flush=True)
            if proc.wait():
                raise RuntimeError(f"bench exit {proc.returncode}")
        finally:
            timer.cancel()
            stop.set()
            worker.join()
            if proc.poll() is None:
                proc.kill()
    summary = summarize(events, samples, targets)
    summary["sampling_errors"] = errors
    steady = summary["phases"]["steady"]
    failed = bool(errors) or steady.get("sample_seconds", 0) < 30 or any(
        c.get("stale_at_front") for c in summary["cards"])
    print(json.dumps(dict(summary=summary, failed=failed)))
    return int(failed)


def aggregate(paths):
    """One file per invocation. A truncated run still contributes one failed batch."""
    if not paths or len({Path(p).resolve() for p in paths}) != len(paths):
        raise ValueError("report requires one distinct JSONL per trigger")
    signature = None
    first, alerts, failures = [], [], []
    for index, path in enumerate(paths, 1):
        with open(path) as stream:
            header = json.loads(next(stream))
            case = header["case"]
            options = header["options"]
            if header["system"] != "Darwin" or options["dry_run"] or options["idle"]:
                raise ValueError("expected native, non-idle runs")
            key = (header["revision"], case, options)
            if signature is not None and key != signature:
                raise ValueError("mixed case, build or probes")
            signature = key
            count = len(case["cards"])
            watched = [c["card"] for c in case["cards"] if c["watch"]]
            first.append([None]*count)
            if watched:
                alerts.append([None]*len(watched))
            last = {}
            try:
                for line in stream:
                    last = json.loads(line)
                if last.get("failed", True):
                    failures.append(dict(run=index, reason=last.get("reason", "incomplete or failed")))
                    continue
                cards = last["summary"]["cards"]
                if len(cards) != count:
                    raise ValueError("card count mismatch")
                times = [c["first_ms"] for c in cards]
                delays = [cards[i]["alert_ms"] for i in watched]
                first[-1] = times
                if watched:
                    alerts[-1] = delays
            except (ValueError, KeyError, TypeError, IndexError):
                failures.append(dict(run=index, reason="invalid trace"))
    return dict(case=case["case"], revision=signature[0], failures=failures,
                first=baseline.latency(first, count),
                alert=baseline.latency(alerts, len(watched)) if watched else None,
                insufficient_triggers=len(paths) < 100)


def main():
    if sys.argv[1:2] == ["report"]:
        result = aggregate(sys.argv[2:])
        print(json.dumps(result))
        return int(bool(result["failures"]) or result["insufficient_triggers"])
    if sys.argv[1:2] == ["history"]:
        print(json.dumps(history()))
        return 0
    if sys.argv[1:2] == ["check"]:
        verify()
    if sys.argv[1:2] in (["-h"], ["--help"], []):
        print("bash Tests/perf.sh phase0 {check [--raw FILE],matrix,history,analyze,"
              "native CASE [--dry-run] [--idle] [--selection] [--counters on|off],report FILE...}")
        return 0
    if sys.argv[1:2] != ["native"]:
        return baseline.main()
    parser = argparse.ArgumentParser()
    parser.add_argument("case")
    parser.add_argument("--selection", action="store_true")
    parser.add_argument("--idle", action="store_true")
    parser.add_argument("--counters", choices=["on", "off"], default="on")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(sys.argv[2:])
    case = next((c for c in baseline.matrix() if c["case"] == args.case), None)
    if case and case["state"] == "mixed":
        # The original client cannot prewarm. Keep the remaining roles explicit.
        for card in case["cards"]:
            if card["mode"] == "preview":
                card["mode"] = "open"
        case["state"] = "mixed-legacy-no-preview"
    if case is None or case["state"] not in (*baseline.STATES, "mixed-legacy-no-preview"):
        parser.error("choose a core case from matrix")
    if args.selection:
        if not case["case"].startswith("1-") or case["state"] != "open" or args.idle:
            parser.error("selection requires a single open card")
        case["cards"][0]["mode"] = "selection"
    print(json.dumps(dict(case=case, options=vars(args), system=platform.system(),
                          revision=sp.check_output(["git", "rev-parse", "HEAD"], text=True).strip())),
          flush=True)
    if args.dry_run:
        windows, targets = layout(case)
        print(json.dumps(dict(windows=windows, targets=[] if args.idle else targets)))
        return 0
    if platform.system() != "Darwin" or "REPLAY" in os.environ:
        parser.error("native requires macOS without REPLAY")
    with tempfile.TemporaryDirectory() as work:
        root = Path(work).resolve()
        build(root)
        return measure(root, case, args)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, ValueError, OSError, sp.SubprocessError, StopIteration, KeyError) as exc:
        print(json.dumps(dict(failed=True, reason=type(exc).__name__, detail=str(exc))))
        sys.exit(1)
