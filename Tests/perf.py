import os, re, sys, subprocess as sp, time, statistics, threading, csv
from pathlib import Path

root = Path(".swift-cache/perf").resolve()
ws = int(sp.check_output(["pgrep","-x","WindowServer"]).split()[0])
out = csv.writer(sys.stdout)
out.writerow("n sources width mode motion sec cpu rss wsCPU wsRSS deviceGPU fps minFPS alertsMs".split())

def snap(pid):
    rows = sp.check_output(["ps","-p",f"{pid},{ws}","-o","pid=,time=,rss="],text=True)
    data = {}
    for line in rows.splitlines():
        p,t,r = line.split()
        total = 0
        for part in t.split(":"):
            total = total*60+float(part)
        data[int(p)] = (total,int(r)/1024)
    return time.monotonic(),data[pid],data[ws]

class MissingWindow(RuntimeError):
    pass

def run(n,s=1,width=560,mode="show",motion="moving",sec=3):
    if not (0 <= n <= 20 and 1 <= s <= 20 and width >= 400 and sec >= 2
            and mode in ("show","dock","freeze","dockwatch","watch","hide")
            and motion in ("moving","still") and (n or mode=="show")):
        sys.exit("Check arguments in Tests/Performance.md")
    try:
        return measure(n,s,width,mode,motion,sec)
    except MissingWindow:
        print("Retrying fixture discovery once",file=sys.stderr)
        return measure(n,s,width,mode,motion,sec)

def measure(n,s,width,mode,motion,sec):
    with sp.Popen([root/"PortalTest.app/Contents/MacOS/PortalTest",str(s),str(width),motion],
                  stdin=sp.PIPE) as src:
        with sp.Popen([root/"bench",str(n),str(s),str(width),mode,str(sec)],
                      env=dict(os.environ,FIXTURE=str(src.pid),MOTION=motion),stdout=sp.PIPE,text=True) as proc:
            timer = threading.Timer(sec+40,proc.kill)
            timer.start()
            gpu, alerts, fps = [], "", None
            try:
                for line in proc.stdout:
                    if line.startswith("START"):
                        a = snap(proc.pid)
                        while time.monotonic()-a[0] < sec-0.12:
                            stats = sp.check_output(["ioreg","-r","-c","AGXAccelerator"])
                            gpu.append(int(re.search(rb'"Device Utilization %"=(\d+)',stats)[1]))
                            time.sleep(.18)
                        b = snap(proc.pid)
                    elif line.startswith("END "):
                        fps,low = map(float,line.split()[1:])
                    elif line.startswith("LIGHT"):
                        src.stdin.write(b"light\n")
                        src.stdin.flush()
                    elif line.startswith("MS "):
                        alerts = line.strip()[3:]
                    else:
                        print(line.strip(),file=sys.stderr)
                if proc.wait() == 4:
                    raise MissingWindow("fixture not listed")
                if proc.returncode or fps is None:
                    raise RuntimeError((n,s,mode,proc.returncode))
            finally:
                timer.cancel()
                if proc.poll() is None: proc.kill()
            dt = b[0]-a[0]
            if b[1][1]<=0 or b[1][0]<a[1][0]: raise RuntimeError("invalid sample")
            metrics = [dt]
            for i in (1,2):
                metrics.extend([(b[i][0]-a[i][0])*100/dt,b[i][1]])
            out.writerow([n,s,width,mode,motion]+[round(x,2) for x in
                         metrics+[statistics.mean(gpu),fps,low]]+[alerts])
            sys.stdout.flush()
            if "watch" in mode and (len(alerts.split(","))!=n or "-1" in alerts):
                raise RuntimeError("missed alert")
            return fps

if len(sys.argv)>1 and sys.argv[1]=="probe":
    rate = run(int(sys.argv[2]),mode=sys.argv[3],sec=2)
    if rate>1:
        sys.exit("RED background >1 fps")
elif len(sys.argv)>1:
    run(*map(int,sys.argv[1:4]),*sys.argv[4:6],sec=int(sys.argv[6]))
else:
    run(0)
    for n in [1,5,10,20]:
        for mode in ["show","dock","freeze","dockwatch","watch","hide"]:
            run(n,mode=mode)
    for s,w,m in [(1,560,"still"),(1,1280,"moving"),(10,560,"moving")]:
        for n in [0,10]:
            run(n,s,w,"show",m)
    run(0)
