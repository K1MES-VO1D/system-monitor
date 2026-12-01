#!/data/data/com.termux/files/usr/bin/bash
# System Monitor - webdashboard voor Termux
# Gebruik: curl -fsSL <URL>/install.sh | bash
set -e

DIR="${SYSMON_DIR:-$HOME/system-monitor}"
BIN="${PREFIX:-/usr/local}/bin"

echo "==> Pakketten installeren (python, termux-api)"
if command -v pkg >/dev/null 2>&1; then
    pkg install -y python termux-api >/dev/null
else
    echo "(pkg niet gevonden, installatie van pakketten overgeslagen)"
fi

mkdir -p "$DIR" "$BIN"

cat > "$DIR/server.py" <<'PYEOF'
import json, os, re, shutil, subprocess, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except Exception:
        return None


def prop(name):
    try:
        return subprocess.run(["getprop", name], capture_output=True, text=True, timeout=3).stdout.strip() or None
    except Exception:
        return None


def cpu_name():
    soc = " ".join(x for x in (prop("ro.soc.manufacturer"), prop("ro.soc.model")) if x)
    if soc:
        return soc
    info = read("/proc/cpuinfo") or ""
    m = re.search(r"^(Hardware|model name)\s*:\s*(.+)$", info, re.M)
    return m.group(2) if m else (prop("ro.hardware") or "Onbekend")


def freq_dirs():
    return [f"/sys/devices/system/cpu/cpu{i}/cpufreq" for i in range(os.cpu_count() or 1)]


def cpu_freqs():
    groups = {}
    for d in freq_dirs():
        m = read(d + "/cpuinfo_max_freq")
        if m and m.isdigit():
            groups[int(m)] = groups.get(int(m), 0) + 1
    return ", ".join(f"{n} x {k / 1e6:.2f} GHz" for k, n in sorted(groups.items(), reverse=True)) or "Onbekend"


def cpu_temp():
    base = "/sys/class/thermal"
    best = None
    try:
        for z in os.listdir(base):
            if not z.startswith("thermal_zone"):
                continue
            t = (read(f"{base}/{z}/type") or "").lower()
            if "cpu" in t or "soc" in t:
                v = read(f"{base}/{z}/temp")
                if v and v.lstrip("-").isdigit():
                    c = int(v) / 1000 if abs(int(v)) > 1000 else int(v)
                    if 1 < c < 150 and (best is None or c > best):
                        best = c
    except Exception:
        pass
    return best


_last = {}


def cpu_usage():
    # 1) /proc/stat (vaak geblokkeerd op Android 8+)
    s = read("/proc/stat")
    if s and s.startswith("cpu"):
        v = list(map(int, s.splitlines()[0].split()[1:]))
        idle, total = v[3] + v[4], sum(v)
        prev = _last.get("stat")
        _last["stat"] = (idle, total)
        if prev is None:
            return 0
        if total > prev[1]:
            return round(100 * (1 - (idle - prev[0]) / (total - prev[1])))
    # 2) huidige / maximale frequentie
    r = []
    for d in freq_dirs():
        c, m = read(d + "/scaling_cur_freq"), read(d + "/cpuinfo_max_freq")
        if c and m and c.isdigit() and m.isdigit() and int(m) > 0:
            r.append(int(c) / int(m))
    if r:
        return round(100 * sum(r) / len(r))
    # 3) load average
    try:
        return min(100, round(100 * os.getloadavg()[0] / (os.cpu_count() or 1)))
    except Exception:
        return 0


def memory():
    info = {}
    for line in (read("/proc/meminfo") or "").splitlines():
        k, _, v = line.partition(":")
        info[k] = int(v.split()[0]) * 1024 if v.split() else 0
    total = info.get("MemTotal", 0)
    avail = info.get("MemAvailable", info.get("MemFree", 0))
    return {"total": total, "available": avail, "used": total - avail}


def storage():
    path = "/data" if os.access("/data", os.R_OK) else os.path.expanduser("~")
    u = shutil.disk_usage(path)
    return {"total": u.total, "used": u.used, "free": u.free}


_battery = {"data": None, "t": 0}


def battery():
    if time.time() - _battery["t"] > 5:
        _battery["t"] = time.time()
        try:
            out = subprocess.run(["termux-battery-status"], capture_output=True, text=True, timeout=5).stdout
            _battery["data"] = json.loads(out)
        except Exception:
            _battery["data"] = None
    return _battery["data"]


STATIC = {"name": cpu_name(), "cores": os.cpu_count() or 1, "freqs": cpu_freqs()}
history = []


def sampler():
    while True:
        history.append(cpu_usage())
        del history[:-60]
        time.sleep(1)


def stats():
    return {
        "cpu": {**STATIC, "temp": cpu_temp(), "usage": history[-1] if history else 0, "history": history},
        "memory": memory(),
        "storage": storage(),
        "battery": battery(),
    }


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/api/stats"):
            body, ctype = json.dumps(stats()).encode(), "application/json"
        else:
            with open(os.path.join(HERE, "index.html"), "rb") as f:
                body, ctype = f.read(), "text/html; charset=utf-8"
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    host = os.environ.get("SYSMON_HOST", "127.0.0.1")
    port = int(os.environ.get("SYSMON_PORT", "8080"))
    threading.Thread(target=sampler, daemon=True).start()
    print(f"System Monitor draait op http://{host}:{port}  (Ctrl+C om te stoppen)")
    ThreadingHTTPServer((host, port), Handler).serve_forever()
PYEOF

cat > "$DIR/index.html" <<'HTMLEOF'
<!doctype html>
<html lang="nl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>System Monitor</title>
<style>
:root{--g:#4caf7d;--d:#2b3036}
*{box-sizing:border-box}
body{margin:auto;font-family:system-ui,sans-serif;color:var(--d);background:#fff;max-width:640px;padding:16px}
.head{background:#f3f5f7;border-radius:16px;padding:16px;font-weight:800;font-size:18px;letter-spacing:.5px}
.tabs{display:flex;gap:8px;overflow-x:auto;margin:12px 0}
.tabs button{border:0;background:none;border-radius:16px;padding:10px 14px;font-size:15px;font-weight:500;color:var(--d);white-space:nowrap}
.tabs button.on{background:var(--d);color:#fff}
h2{color:var(--g);font-weight:500;font-size:20px;margin:22px 0 8px;border-left:6px solid var(--g);padding-left:10px}
.row{display:flex;align-items:center;padding:6px 0;font-size:16px}
.row:before{content:"";width:6px;height:6px;background:#ccc;margin-right:10px}
.row span:first-child{flex:1}
.v{color:var(--g);font-weight:500}.p{width:48px;text-align:right;font-weight:500}
.big{font-size:32px;font-weight:700}
.sub{color:var(--g);font-size:14px}
canvas{width:100%;height:110px;margin-top:10px}
.bat{display:flex;gap:16px;align-items:center}.bat>div:first-child{flex:1}
.cell{width:90px;height:190px;background:#f3f5f7;border-radius:16px;padding:6px;display:flex;align-items:flex-end}
.cell div{width:100%;background:var(--g);border-radius:12px;transition:height .5s}
</style></head><body>
<div class="head">SYSTEM MONITOR</div>
<div class="tabs" id="tabs"></div>
<div id="app"></div>
<script>
const TABS=["Dashboard","CPU","Geheugen","Batterij"];let tab=0,s=null;
const gb=b=>(b/1073741824).toFixed(2)+" GB";
const row=(l,v,p)=>`<div class="row"><span>${l}</span><span class="${p?'':'v'}">${v}</span>${p?`<span class="p">${p}</span>`:""}</div>`;
const pct=(a,t)=>t?Math.round(a*100/t):0;
const HEALTH={GOOD:"Goed",OVERHEAT:"Oververhit",DEAD:"Defect",COLD:"Koud",OVER_VOLTAGE:"Overspanning",UNSPECIFIED_FAILURE:"Storing"};
const STATUS={CHARGING:"Opladen",DISCHARGING:"Ontladen",FULL:"Vol",NOT_CHARGING:"Niet opladen"};
const PLUG={PLUGGED_AC:"Netstroom",PLUGGED_USB:"USB",PLUGGED_WIRELESS:"Draadloos",UNPLUGGED:"Niet aangesloten"};
function cpu(){const c=s.cpu;return `<h2>CPU-overzicht</h2>${row("CPU-naam",c.name)}${row("CPU-kernen",c.cores)}
${row("CPU-temperatuur",c.temp==null?"n.v.t.":c.temp.toFixed(0)+"°C")}
<div class="row" style="justify-content:space-between"><div><div>CPU-frequentie</div><div class="sub">${c.freqs}</div></div><div class="big">${c.usage}%</div></div>
<canvas id="g" width="600" height="220"></canvas>`}
function bat(){const b=s.battery;if(!b)return `<h2>Batterij-overzicht</h2><p>Geen data. Installeer de app <b>Termux:API</b> (F-Droid) en voer <code>pkg install termux-api</code> uit.</p>`;
return `<h2>Batterij-overzicht</h2><div class="bat"><div>${row("Niveau",b.percentage+"%")}${row("Gezondheid",HEALTH[b.health]||b.health)}
${row("Temperatuur",b.temperature!=null?Math.round(b.temperature)+"°C":"n.v.t.")}${row("Status",STATUS[b.status]||b.status)}${row("Voeding",PLUG[b.plugged]||b.plugged)}</div>
<div class="cell"><div style="height:${Math.max(2,b.percentage)}%"></div></div></div>`}
function mem(){const m=s.memory,t=s.storage;return `<h2>Geheugen-overzicht</h2>${row("Totaal geheugen",gb(m.total))}
${row("Gebruikt geheugen",gb(m.used),pct(m.used,m.total)+"%")}${row("Beschikbaar geheugen",gb(m.available),pct(m.available,m.total)+"%")}
<h2>Opslag-overzicht</h2>${row("Totale opslag",gb(t.total))}${row("Gebruikte opslag",gb(t.used),pct(t.used,t.total)+"%")}${row("Beschikbare opslag",gb(t.free),pct(t.free,t.total)+"%")}`}
function graph(){const c=document.getElementById("g");if(!c)return;const x=c.getContext("2d"),W=c.width,H=c.height,h=s.cpu.history;
x.clearRect(0,0,W,H);x.fillStyle="#bbb";for(let i=6;i<H;i+=24)for(let j=6;j<W;j+=24)x.fillRect(j,i,2,2);
if(h.length<2)return;const st=W/59;x.beginPath();x.moveTo(0,H);h.forEach((v,i)=>x.lineTo(i*st,H*(1-v/100)));x.lineTo((h.length-1)*st,H);
x.fillStyle="rgba(214,239,224,.7)";x.fill();x.beginPath();h.forEach((v,i)=>{const y=H*(1-v/100);i?x.lineTo(i*st,y):x.moveTo(0,y)});
x.strokeStyle="#4caf7d";x.lineWidth=3;x.stroke()}
function render(){if(!s)return;document.getElementById("app").innerHTML=[cpu()+bat()+mem(),cpu(),mem(),bat()][tab];graph()}
function tabs(){document.getElementById("tabs").innerHTML=TABS.map((t,i)=>`<button class="${i==tab?"on":""}" onclick="tab=${i};tabs();render()">${t}</button>`).join("")}
async function tick(){try{s=await (await fetch("/api/stats")).json();render()}catch(e){}}
tabs();tick();setInterval(tick,1000);
</script></body></html>
HTMLEOF

cat > "$BIN/sysmon" <<'EOF'
#!/usr/bin/env bash
# sysmon          -> alleen op deze telefoon (http://localhost:8080)
# sysmon --lan    -> ook bereikbaar vanaf andere apparaten in je wifi
DIR="${SYSMON_DIR:-$HOME/system-monitor}"
[ "$1" = "--lan" ] && export SYSMON_HOST=0.0.0.0
exec python "$DIR/server.py"
EOF
chmod +x "$BIN/sysmon"

echo
echo "Klaar! Start met:   sysmon"
echo "Open daarna:        http://localhost:8080"
echo "Voor andere apparaten in je netwerk: sysmon --lan"
echo "Batterij-info vereist de Android-app Termux:API (F-Droid)."
