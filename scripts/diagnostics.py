"""Sums up diagnostics reports for scripts/diagnostics.sh."""
import argparse, collections, glob, json, os, re, subprocess, sys

parser = argparse.ArgumentParser()
parser.add_argument("file")
parser.add_argument("--raw", action="store_true")
parser.add_argument("--build")
parser.add_argument("--platform")
args = parser.parse_args()

text = open(args.file).read()
rows = json.loads(text[text.index("["):])[0].get("results", [])
reports = []
for row in rows:
    if (args.build and row["build"] != args.build) or (args.platform and row["platform"] != args.platform):
        continue
    reports.append((row, json.loads(row["body"])))

# Symbols by the UUID each binary was built with.
symbols = {}
for folder in [os.path.expanduser("~/Library/Application Support/Marquee Symbols"), os.environ.get("SYMBOLS", "")]:
    for path in glob.glob(os.path.join(folder, "**", "*.dSYM"), recursive=True) + glob.glob(os.path.join(folder, "Marquee.app", "**", "Marquee*"), recursive=True) if folder else []:
        found = subprocess.run(["dwarfdump", "--uuid", path], capture_output=True, text=True).stdout
        for uuid, arch, binary in re.findall(r"UUID: (\S+) \((\S+)\) (.+)", found):
            symbols.setdefault(uuid, (arch, binary))

names = {}
def named(frame, images):
    """`Marquee+0x1a2b` as the function it is in, when this Mac has that build's symbols."""
    match = re.match(r"(.+)\+0x([0-9a-f]+)$", frame)
    if not match or images.get(match[1]) not in symbols:
        return frame
    key = (images[match[1]], match[2])
    if key not in names:
        arch, binary = symbols[key[0]]
        base = 0x100000000
        result = subprocess.run(["atos", "-arch", arch, "-o", binary, "-l", hex(base), hex(base + int(match[2], 16))], capture_output=True, text=True).stdout.strip()
        names[key] = result if result and not result.startswith("0x") else frame
    return names[key]

events = []
for row, report in reports:
    for event in report["events"]:
        if args.raw:
            event["os"] = report.get("os", "")
        event["_"] = (row["platform"], report["device"], row["build"], row["install"], report.get("images", {}))
        events.append(event)

if args.raw:
    for event in events:
        platform, device, build, install, images = event.pop("_")
        if event.get("stack"):
            event["stack"] = [named(f, images) for f in event["stack"]]
        print(json.dumps({"platform": platform, "device": device, "os": event.pop("os", ""), "build": build, "install": install[:8], **event}))
    sys.exit()

devices = {(e["_"][1], e["_"][3][:8]) for e in events}
print(f"{len(events)} events in {len(reports)} reports from {len(devices)} devices: {', '.join(sorted(d for d, _ in devices)) or 'none'}")
print(f"Builds: {', '.join(sorted({e['_'][2] for e in events})) or 'none'}\n")
num = lambda e, k: (e.get("n") or {}).get(k, 0)
code = lambda e, k: (e.get("x") or {}).get(k, "")
of = lambda *kinds: [e for e in events if e["k"] in kinds]

def grouped(title, chosen, key, line):
    if not chosen:
        return
    print(f"== {title}")
    groups = collections.defaultdict(list)
    for e in chosen:
        groups[key(e)].append(e)
    for k, g in sorted(groups.items(), key=lambda i: -len(i[1])):
        print(f"{len(g):5}x  " + line(k, g))
    print()

def stack_key(e):
    images = e["_"][4]
    if e["k"] == "crash" and code(e, "image"):
        images = {**images, "Marquee": code(e, "image")}
    frames = [named(f, images) for f in e.get("stack") or []]
    # What the app was doing, not the system functions under it.
    ours = [f for f in frames if "(in Marquee" in f or f.startswith("Marquee")]
    return tuple((ours or frames)[:6]), e.get("s")

def stack_line(k, g):
    frames, screen = k
    worst = max((num(e, "ms") for e in g), default=0)
    head = f"on {screen or '?'}, {', '.join(sorted({e['_'][0] for e in g}))}"
    if worst:
        head += f", worst {worst:.0f} ms"
    signals = {code(e, "signal") for e in g} - {""}
    if signals:
        head += f", {', '.join(signals)}"
    return head + "".join(f"\n          {f}" for f in frames)

grouped("Crashes", of("crash", "system.crash"), stack_key, stack_line)
grouped("Ended on screen without a crash (memory, watchdog or power)", of("vanished"), lambda e: (e["_"][0], e.get("s")),
        lambda k, g: f"on {k[1]}, {k[0]}, up to {max(num(e, 'memory_mb') for e in g):.0f} MB")
grouped("Hangs", of("hang", "system.hang"), stack_key, stack_line)

shown = of("frames")
if shown:
    print("== Dropped frames by screen (share of the frames that were due)")
    by = collections.defaultdict(lambda: [0, 0, 0, 0])
    for e in shown:
        t = by[(e["_"][0], e.get("s"))]
        t[0] += num(e, "dropped"); t[1] += num(e, "frames"); t[2] += num(e, "hitches"); t[3] = max(t[3], num(e, "worst_ms"))
    for (platform, screen), (dropped, frames, hitches, worst) in sorted(by.items(), key=lambda i: -i[1][0] / max(1, i[1][0] + i[1][1])):
        print(f"  {100 * dropped / max(1, dropped + frames):5.1f}%  {platform:7} {screen or '?':22} {dropped:.0f} dropped, {hitches:.0f} stutters, worst {worst:.0f} ms")
    print()

starts = sorted(num(e, "ms") for e in of("play.start"))
if starts:
    print(f"== Playback\n  {len(starts)} starts: typical {starts[len(starts) // 2]:.0f} ms, slowest {starts[-1]:.0f} ms")
    ends = of("play.end")
    print(f"  {sum(num(e, 'seconds') for e in ends) / 3600:.1f} hours played, {sum(num(e, 'dropped') for e in ends):.0f} pictures dropped")
    print()
describe = lambda e: " ".join(filter(None, (code(e, k) for k in ("engine", "source", "container", "picture"))))
grouped("Playback stalls not caused by a jump", [e for e in of("play.stall") if code(e, "jump") != "yes"], describe, lambda k, g: f"{k}, worst {max(num(e, 'ms') for e in g):.0f} ms")
grouped("Playback failures", of("play.fail"), lambda e: (code(e, "error"), describe(e)), lambda k, g: f"{k[0]}: {k[1]}")
def steps(e):
    """How far an opening got: each step the website timed, then what the video element said."""
    done = [f"{name} {num(e, name + '_ms') / 1000:.1f} s" for name in ("search", "engine", "loadstart", "metadata", "data", "canplay") if name + "_ms" in (e.get("n") or {})]
    more = [f"{code(e, k)}" for k in ("route", "why") if code(e, k)] + ([f"{num(e, 'mbps'):.1f} Mbit/s"] if num(e, "mbps") else [])
    return f"\n          {num(e, 'ms') / 1000:.0f} s, {e['_'][1]}: " + ", ".join(done + more or ["nothing happened"])

grouped("Sources given up on", of("play.giveup"), describe, lambda k, g: k + "".join(steps(e) for e in g[-5:] if e["_"][0] == "web"))
grouped("Still opening after 15 seconds", of("play.slow"), describe, lambda k, g: k + "".join(steps(e) for e in g[-5:]))

nets = collections.defaultdict(lambda: [0, 0, 0, 0, set()])
for e in of("net"):
    t = nets[code(e, "service")]
    t[0] += num(e, "requests"); t[1] += num(e, "failed"); t[2] += num(e, "slow"); t[3] = max(t[3], num(e, "worst_ms"))
    if code(e, "error"): t[4].add(code(e, "error"))
if nets:
    print("== Network")
    for service, (requests, failed, slow, worst, errors) in sorted(nets.items(), key=lambda i: -i[1][1]):
        print(f"  {service:14} {requests:.0f} requests, {failed:.0f} failed, {slow:.0f} over 3 s, worst {worst:.0f} ms {' '.join(sorted(errors))}")
grouped("Memory warnings", of("memory.warning"), lambda e: (e["_"][0], e.get("s")), lambda k, g: f"on {k[1]}, {k[0]}, up to {max(num(e, 'memory_mb') for e in g):.0f} MB")
