#!/usr/bin/env python3
"""What the bar shows about your work: your app's numbers, Claude usage, GitHub, your servers and the next meeting.

  desk.py app|claude|github|servers|meeting   print one bar module (Waybar runs these)
  desk.py open github|meeting             what a click does
  desk.py statusline                      Claude Code's status line; it also records the usage for the bar

Servers to watch go in desk.json next to this file: {"servers": {"API": "https://example.com/health"}}
For revenue and active users, add "revenuecat_project": "proj..." there, and keep a RevenueCat v2 key that can only
read the overview metrics in the keyring:
  secret-tool store --label="RevenueCat for the bar" app desk key revenuecat
"""
import json, os, re, subprocess, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from html import escape
from pathlib import Path

HOME = Path.home()
USAGE = HOME / ".local/state/claude-usage.json"
RUN = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp"))


def show(text="", tooltip="", css=""):
    print(json.dumps({"text": text, "tooltip": tooltip, "class": css}))  # empty text hides the module


def left(seconds):
    minutes = max(0, int(seconds // 60))
    days, hours, minutes = minutes // 1440, minutes // 60 % 24, minutes % 60
    return f"{days}d {hours}h" if days else f"{hours}h {minutes:02}m" if hours else f"{minutes}m"


def config(key):
    try:
        return json.loads(Path(__file__).with_name("desk.json").read_text()).get(key)
    except (OSError, ValueError):
        return None


# The app: RevenueCat's overview, whose revenue and active users cover the last 28 days.
def app():
    project = config("revenuecat_project")
    key = project and subprocess.run(["secret-tool", "lookup", "app", "desk", "key", "revenuecat"],
                                     capture_output=True, text=True).stdout.strip()
    if not key:
        return show()
    request = urllib.request.Request(f"https://api.revenuecat.com/v2/projects/{project}/metrics/overview?currency=EUR",
                                     headers={"Authorization": f"Bearer {key}"})
    try:
        with urllib.request.urlopen(request, timeout=20) as answer:
            values = {m["id"]: m["value"] for m in json.load(answer)["metrics"]}
        text = f"\uf201  €{values['revenue']:,.0f}   \uf0c0  {values['active_users']:,.0f}"
    except (OSError, ValueError, KeyError) as error:
        return show("\uf201  ?", escape(f"RevenueCat: {error}"), "muted")
    rows = [("Revenue, last 28 days", "revenue", "€"), ("Active users, last 28 days", "active_users", ""),
            ("New customers, last 28 days", "new_customers", ""), ("Monthly recurring revenue", "mrr", "€"),
            ("Active subscriptions", "active_subscriptions", ""), ("Active trials", "active_trials", "")]
    show(text, "\n".join(f"{name}: {unit}{values[id]:,.0f}" for name, id, unit in rows if id in values))


# Claude: Claude Code hands its status line the plan's limits, so no token or extra request is needed.
def statusline():
    data = json.load(sys.stdin)
    limits = data.get("rate_limits")
    if limits:
        USAGE.parent.mkdir(parents=True, exist_ok=True)
        tmp = USAGE.with_suffix(f".{os.getpid()}")
        tmp.write_text(json.dumps(limits))
        tmp.replace(USAGE)
    parts = [(data.get("model") or {}).get("display_name", "Claude")]
    parts += [f"{name} {used:.0f}%" for name, used, _ in usage(limits or {})]
    print(" · ".join(parts))


def usage(limits):
    for key, name in (("five_hour", "5h"), ("seven_day", "week")):
        window = limits.get(key) or {}
        if window.get("used_percentage") is None:
            continue
        resets = window.get("resets_at") or 0
        over = resets and resets < time.time()
        yield name, 0 if over else window["used_percentage"], 0 if over else resets


def claude():
    try:
        rows = list(usage(json.loads(USAGE.read_text())))
    except (OSError, ValueError):
        rows = []
    if not rows:
        return show()
    limit, worst, _ = max(rows, key=lambda row: row[1])  # the one that will stop you first
    lines = [f"{name}: {used:.0f}% used" + (f", resets in {left(resets - time.time())}" if resets else "")
             for name, used, resets in rows]
    lines.append(f"As of {datetime.fromtimestamp(USAGE.stat().st_mtime):%a %H:%M}, from Claude Code in a terminal")
    show(f"  {limit} {worst:.0f}%", "\n".join(lines), "critical" if worst >= 90 else "warning" if worst >= 70 else "")


# GitHub: what needs you. Failing workflows on the main branch of the repos you pushed to lately, and reviews.
def gh(path):
    out = subprocess.run(["gh", "api", path], capture_output=True, text=True, timeout=30)
    if out.returncode:
        raise RuntimeError(out.stderr.strip() or "gh failed")
    return json.loads(out.stdout)


def failing(repo):
    since = (datetime.now(timezone.utc) - timedelta(days=14)).strftime("%Y-%m-%d")
    runs = gh(f"repos/{repo['full_name']}/actions/runs?branch={repo['default_branch']}"
              f"&status=completed&exclude_pull_requests=true&per_page=50&created=%3E{since}")["workflow_runs"]
    latest = {}
    for run in runs:  # newest first
        if run["conclusion"] not in ("skipped", "cancelled", "neutral") and run["event"] not in ("pull_request", "dynamic"):  # dynamic: Dependabot
            latest.setdefault(run["workflow_id"], run)
    return [(f"Failing: {repo['name']} / {r['name']}", r["html_url"]) for r in latest.values() if r["conclusion"] != "success"]


def github_items():
    repos = [r for r in gh("user/repos?sort=pushed&per_page=20") if r["permissions"]["push"] and not r["archived"]][:8]
    with ThreadPoolExecutor(8) as pool:
        broken = [item for items in pool.map(failing, repos) for item in items]
        asked, mine = pool.map(lambda q: gh(f"search/issues?per_page=20&q=is:open+is:pr+archived:false+{q}")["items"],
                               ("review-requested:@me", "author:@me"))
    name = lambda pr: f"{pr['repository_url'].rsplit('/', 1)[1]}: {pr['title']}"
    return broken, [(f"Review: {name(p)}", p["html_url"]) for p in asked], [(f"Yours: {name(p)}", p["html_url"]) for p in mine]


def github():
    try:
        broken, reviews, mine = github_items()
    except (RuntimeError, OSError, ValueError, subprocess.TimeoutExpired) as error:
        return show("  ?", escape(f"GitHub: {error}"), "muted")
    text = "" + (f"  {len(broken)} failing" if broken else "") + (f"  {len(reviews)} to review" if reviews else "")
    lines = [title for title, _ in broken + reviews + mine] or ["Nothing needs you"]
    if not broken:
        lines.insert(0, "Main branches are passing")
    show(text, escape("\n".join(lines)), "critical" if broken else "warning" if reviews else "")


def open_github():
    items = [item for group in github_items() for item in group] + [("Notifications", "https://github.com/notifications")]
    pick = subprocess.run(["fuzzel", "--dmenu", "--index", "--width", "80"], text=True, capture_output=True,
                          input="\n".join(title for title, _ in items)).stdout.strip()
    if pick.isdigit():
        subprocess.Popen(["xdg-open", items[int(pick)][1]])


# Servers: is the app up, from here?
def code(url):
    out = subprocess.run(["curl", "-so", "/dev/null", "-w", "%{http_code}", "--max-time", "10", "--retry", "2",
                          "--retry-delay", "3", "--retry-all-errors", url], capture_output=True, text=True)
    return int(out.stdout or 0)


def servers():
    urls = config("servers")
    if not urls:
        return show()
    with ThreadPoolExecutor(8) as pool:
        codes = dict(zip(urls, pool.map(code, urls.values())))
    down = [name for name, status in codes.items() if not 200 <= status < 400]
    if len(down) == len(urls) and not code("https://github.com"):
        return show("  offline", "No internet connection", "muted")
    state = RUN / "desk-servers-down"
    before = state.read_text().splitlines() if state.exists() else []
    for name in set(down) - set(before):
        subprocess.run(["notify-send", "-u", "critical", "-a", "Servers", f"{name} is down", f"{urls[name]} answered {codes[name] or 'nothing'}"])
    for name in set(before) - set(down):
        subprocess.run(["notify-send", "-a", "Servers", f"{name} is back"])
    state.write_text("\n".join(down))
    lines = [f"{'DOWN' if name in down else 'Up'}: {name} ({status or 'no answer'})" for name, status in codes.items()]
    show("" + (f"  {', '.join(down)} down" if down else ""), escape("\n".join(lines)), "critical" if down else "ok")


# Meetings: from the calendars set up in Evolution, which GNOME Calendar shares.
def meetings():
    import gi
    gi.require_version("ECal", "2.0")
    gi.require_version("EDataServer", "1.2")
    from gi.repository import ECal, EDataServer, ICalGLib
    now, found = time.time(), []
    registry = EDataServer.SourceRegistry.new_sync(None)
    for source in registry.list_enabled(EDataServer.SOURCE_EXTENSION_CALENDAR):
        if source.get_uid() == "birthdays":
            continue
        try:
            client = ECal.Client.connect_sync(source, ECal.ClientSourceType.EVENTS, 10, None)
        except Exception:
            continue  # one calendar offline must not hide the others

        def each(comp, start, end, *_):
            begin, finish = (t.as_timet_with_zone(t.get_timezone()) for t in (start, end))
            if not start.is_date() and finish > now and begin < now + 12 * 3600 and comp.get_status() != ICalGLib.PropertyStatus.CANCELLED:
                text = " ".join(filter(None, (comp.get_location(), comp.get_description())))
                link = re.search(r"https://[^\s<>\"]*(?:meet\.google|zoom\.us|teams\.|whereby|webex)[^\s<>\"]*", text)
                found.append((begin, finish, comp.get_summary() or "Busy", link and link[0]))
            return True
        client.generate_instances_sync(int(now) - 86400, int(now) + 12 * 3600, None, each)
    return sorted(found, key=lambda m: m[:3])


def meeting():
    found = meetings()
    if not found:
        return show()
    begin, _, title, _ = found[0]
    wait = begin - time.time()
    when = "now" if wait <= 0 else f"in {left(wait)}" if wait < 3600 else f"{datetime.fromtimestamp(begin):%H:%M}"
    lines = [f"{datetime.fromtimestamp(b):%H:%M} – {datetime.fromtimestamp(e):%H:%M}  {t}" for b, e, t, _ in found]
    show(escape(f"  {title[:30]} {when}"), escape("\n".join(lines)), "warning" if wait < 600 else "")


def open_meeting():
    link = next((m[3] for m in meetings()[:1] if m[3]), None)
    subprocess.Popen(["xdg-open", link] if link else ["gnome-calendar"])


if __name__ == "__main__":
    commands = {("app",): app, ("claude",): claude, ("github",): github, ("servers",): servers, ("meeting",): meeting, ("statusline",): statusline,
                ("open", "github"): open_github, ("open", "meeting"): open_meeting}
    run = commands.get(tuple(sys.argv[1:]))
    if not run:
        sys.exit(__doc__)
    run()
