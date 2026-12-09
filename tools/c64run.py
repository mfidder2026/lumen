#!/usr/bin/env python3
"""Run a C64 program in VICE without anyone watching, type input, and print the C64 screen as text.

    python3 c64run.py spel.prg                         # start, wait, show the screen
    python3 c64run.py spel.prg --type "" --type "n"    # then RETURN, then "n" + RETURN; screen after each
    python3 c64run.py spel.prg --shot scherm.png       # also save a screenshot (look at it with view_image)
    python3 c64run.py spel.prg --sprites --nowarp      # also report every sprite that was on: place, colour, shape

Every screen is printed between lines of dashes. A BASIC error (?SYNTAX ERROR IN 120 and the like) is also printed
on a line of its own that starts with FOUT:, and the exit code is then 1. The emulator runs in warp mode, so a few
seconds of waiting are minutes of C64 time; --wait sets them (default 3 seconds per step).

VICE writes its log to vice.log (or --log FILE); after a FOUT: the last lines of it are printed too. VICE is always
closed at the end, also when this script is stopped or times out: it runs in a process group of its own, and a
watchdog ends that group after --max seconds even if this script was killed.
"""
import argparse, os, re, signal, socket, subprocess, sys, time

VICE = os.environ.get("VICE", "/Users/fremen/Development/Tools/vice-arm64-gtk3-3.10/bin/x64sc")
WINDOWS = os.name == "nt"


def c1541_pad():
    """c1541 staat naast x64sc (op Windows als c1541.exe)."""
    return os.path.join(os.path.dirname(VICE), "c1541.exe" if WINDOWS else "c1541")


_opties = None


def trap_optie():
    """De optie voor de snelle virtuele drive 8: -trapdevice8 in VICE 3.10, -virtualdev8 in 3.9 en eerder."""
    global _opties
    if _opties is None:
        _opties = subprocess.run([VICE, "-help"], capture_output=True, text=True, errors="replace").stdout
    return "-trapdevice8" if "-trapdevice8" in _opties else "-virtualdev8"


def start_vice(args, **kw):
    """Start VICE los van dit script: op de Mac/Linux in een eigen sessie (bin/x64sc is daar een script dat de echte
    emulator als kind start), op Windows in een eigen procesgroep (x64sc.exe is de emulator zelf)."""
    if WINDOWS:
        kw["creationflags"] = kw.get("creationflags", 0) | subprocess.CREATE_NEW_PROCESS_GROUP
    else:
        kw["start_new_session"] = True
    return subprocess.Popen(args, **kw)


def waakhond(pid, seconden):
    """Een los proces dat VICE na `seconden` hard stopt, ook als dit script zelf gestopt is."""
    if WINDOWS:
        # alleen als het pid dan nog een x64sc.exe is: een pid kan intussen aan een ander proces gegeven zijn
        naam = os.path.basename(VICE)
        code = (f"import subprocess,time; time.sleep({seconden}); subprocess.run(['taskkill','/F','/T','/PID',"
                f"'{pid}','/FI','IMAGENAME eq {naam}'], capture_output=True)")
        subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         stdin=subprocess.DEVNULL,
                         creationflags=subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP)
    else:
        subprocess.Popen(["/bin/sh", "-c", f"sleep {seconden}; kill -9 -{pid} 2>/dev/null"], start_new_session=True,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def stop_vice(proc, hard=False):
    """Stopt VICE en alles wat het startte. Geeft False als het al weg was. Alleen dit ene proces, nooit alle VICE's."""
    if WINDOWS:
        if proc.poll() is not None:
            return False
        subprocess.run(["taskkill", "/T"] + (["/F"] if hard else []) + ["/PID", str(proc.pid)], capture_output=True)
        return True
    try:
        os.killpg(proc.pid, signal.SIGKILL if hard else signal.SIGTERM)
        return True
    except (ProcessLookupError, PermissionError):   # already gone (a zombie group answers EPERM)
        return False


def screen_text(dump):
    """The 40x25 screen from a monitor dump of $0400-$07e7, screen codes turned into readable text."""
    codes = [32] * 1000
    for line in dump.splitlines():
        m = re.search(r">C:([0-9a-f]{4})\s+(.*)", line)
        if not m:
            continue
        addr = int(m.group(1), 16)
        count = max(0, min(16, 0x07E8 - addr))   # the bytes come first, the monitor's own text column after them
        for i, b in enumerate(m.group(2).split()[:count]):
            if 0 <= addr - 0x0400 + i < 1000:
                codes[addr - 0x0400 + i] = int(b, 16)
    out = []
    for c in codes[:1000]:
        c &= 0x7F                     # reversed characters (the cursor) read as normal ones
        if c == 0: ch = "@"
        elif 1 <= c <= 26: ch = chr(ord("a") + c - 1)
        elif c == 27: ch = "["
        elif c == 28: ch = "£"
        elif c == 29: ch = "]"
        elif 32 <= c <= 63: ch = chr(c)
        elif 65 <= c <= 90: ch = chr(c)   # shifted letters: capitals in the lower-case set
        else: ch = "#"                    # a graphics character
        out.append(ch)
    rows = ["".join(out[i:i + 40]).rstrip() for i in range(0, len(out), 40)]
    return "\n".join(rows).rstrip("\n")


class Monitor:
    """One connection to VICE's remote monitor for the whole run: VICE takes one at a time, and text sent to it while
    the C64 runs stops the C64 until the monitor gets x."""
    def __init__(self, port):
        for attempt in range(40):
            try:
                self.s = socket.create_connection(("127.0.0.1", port), timeout=10)
                break
            except OSError:
                if attempt == 39:
                    raise
                time.sleep(0.25)
        self.s.settimeout(0.2)
        self.buf = b""
        self.n = 0

    def run(self, commands):
        """Stops the emulator, runs monitor commands, and lets it go on (x). Returns what the monitor said.

        VICE can answer seconds late (the first time it stops a C64 in warp). Reading until a pause then returned
        the answer to the command before, and every screen was one step behind. And of several commands sent at
        once to a running C64, VICE only ran the first: a key buffer without its length, a RETURN that never came.
        So: first stop the C64 with a marker (a dump of an address of its own) and read until it is back; then
        send each command with a marker of its own, one at a time."""
        self.n = self.n % 250 + 1
        tag = f"ff{self.n:02x}"
        self._say(f"m {tag} {tag}", re.compile((r">C:" + tag + r" [^\n]*\n\(C:\$[0-9a-f]{4}\) ").encode()))
        # stopped, VICE reads one line each time something arrives: one command per send, and wait for its prompt
        data = "".join(self._say(c, re.compile(rb"\(C:\$[0-9a-f]{4}\) $")) for c in commands)
        self.s.sendall(b"x\n")
        return data

    def _say(self, command, marker):
        """Sends one command line and returns its answer, read up to `marker`."""
        self.s.sendall((command + "\n").encode())
        end = time.time() + 30
        while not marker.search(self.buf) and time.time() < end:
            try:
                chunk = self.s.recv(65536)
                if not chunk:
                    break
                self.buf += chunk
            except socket.timeout:
                pass
        m = marker.search(self.buf)
        if not m:
            data, self.buf = self.buf, b""
        else:
            data, self.buf = self.buf[:m.start()], self.buf[m.end():]
        # what a late answer to an earlier call left: only what follows its marker belongs to this one
        return re.split(rb">C:ff[0-9a-f]{2} [^\n]*\n\(C:\$[0-9a-f]{4}\) ", data)[-1].decode("latin-1")


def dump_bytes(dump):
    """{address: byte} from a monitor dump."""
    out = {}
    for line in dump.splitlines():
        m = re.search(r">C:([0-9a-f]{4})\s+(.*)", line)
        if m:
            addr = int(m.group(1), 16)
            for i, b in enumerate(m.group(2).split()[:16]):
                if re.fullmatch(r"[0-9a-f]{2}", b):
                    out[addr + i] = int(b, 16)
    return out


class Sprites:
    """What the VIC-II showed while the program ran: every sprite that was switched on, where, and what it looked like."""
    def __init__(self):
        self.seen = {}
        self.samples = 0

    def sample(self, mon):
        # one command per run: the monitor answers a second one too late for the read
        regs = dump_bytes(mon.run(["m d000 d02e"]))
        regs.update(dump_bytes(mon.run(["m 07f8 07ff"])))
        if 0xD015 not in regs:
            return
        self.samples += 1
        for n in range(8):
            if not regs[0xD015] >> n & 1:
                continue
            x = regs.get(0xD000 + 2 * n, 0) + 256 * (regs.get(0xD010, 0) >> n & 1)
            y = regs.get(0xD001 + 2 * n, 0)
            ptr = regs.get(0x07F8 + n, 0)
            s = self.seen.setdefault(n, {"xs": [], "ys": [], "ptr": set(), "col": set(), "count": 0, "shape": None,
                                         "big": (regs.get(0xD01D, 0) >> n & 1, regs.get(0xD017, 0) >> n & 1)})
            s["count"] += 1
            s["xs"].append(x); s["ys"].append(y)
            s["col"].add(regs.get(0xD027 + n, 0) & 15)
            if ptr not in s["ptr"]:
                s["ptr"].add(ptr)
                mem = dump_bytes(mon.run([f"m {ptr * 64:04x} {ptr * 64 + 62:04x}"]))
                s["shape"] = (ptr, [mem.get(ptr * 64 + i, 0) for i in range(63)])

    def report(self, title):
        print(f"--- sprites {title} ({self.samples} keer gekeken) ---")
        if not self.seen:
            print("geen sprite aan gezien (v+21 bleef 0). Te snel weer uit? Probeer --nowarp, of kijk of poke v+21 er staat.")
            return
        for n, s in sorted(self.seen.items()):
            inside = [24 <= x <= 320 and 50 <= y <= 229 for x, y in zip(s["xs"], s["ys"])]
            part = [-23 < x - 24 < 320 and 29 < y < 250 for x, y in zip(s["xs"], s["ys"])]
            where = ("in beeld" if all(inside) else "soms in beeld" if any(part) else
                     "BUITEN BEELD: zichtbaar is x 24..320 en y 50..229; zet x met v+%d en y met v+%d" % (2 * n, 2 * n + 1))
            print(f"sprite {n}: aan in {s['count']} van {self.samples} metingen; x {min(s['xs'])}..{max(s['xs'])}, "
                  f"y {min(s['ys'])}..{max(s['ys'])}: {where}")
            ptr, data = s["shape"]
            print(f"  pointer {ptr} (adres {ptr * 64}), kleur {sorted(s['col'])}, "
                  f"breed x2: {'ja' if s['big'][0] else 'nee'}, hoog x2: {'ja' if s['big'][1] else 'nee'}")
            if not any(data):
                print(f"  VORM LEEG: op adres {ptr * 64} staan alleen nullen. Staat de data daar? pointer = adres / 64")
            elif set(data) == {255}:
                print(f"  VORM VOL: een blok van 24x21 zonder vorm")
            else:
                print("  vorm (laatst gezien):")
                for r in range(21):
                    print("   ", "".join(f"{b:08b}" for b in data[r * 3:r * 3 + 3]).replace("1", "X").replace("0", "."))
        print("Kijk ook naar --shot met view_image: daar zie je of de sprite op de goede plek staat.")


def petscii(text):
    """What the keyboard sends for this text (unshifted letters, as the C64 starts)."""
    out = []
    for ch in text:
        if "a" <= ch <= "z": out.append(ord(ch) - 32)
        elif "A" <= ch <= "Z": out.append(ord(ch) + 32)
        elif 32 <= ord(ch) <= 63: out.append(ord(ch))
    return out + [13]


def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0)); p = s.getsockname()[1]; s.close(); return p


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("program", help=".prg (or .d64) to autostart")
    ap.add_argument("--type", action="append", default=[], help="a line to type, followed by RETURN; \"\" is RETURN alone")
    ap.add_argument("--wait", type=float, default=3, help="seconds to wait after the start and after each line")
    ap.add_argument("--shot", help="save a screenshot of the last screen as PNG")
    ap.add_argument("--log", default="vice.log", help="VICE's log file (default vice.log)")
    ap.add_argument("--max", type=int, help="seconds after which VICE is closed whatever happens")
    ap.add_argument("--sprites", action="store_true", help="watch the sprites during each wait and report them")
    ap.add_argument("--nowarp", action="store_true", help="run at real speed (an intro with a sprite is over in a flash in warp)")
    a = ap.parse_args()
    if not os.path.exists(VICE):
        sys.exit("VICE is not at " + VICE)
    if not os.path.exists(a.program):
        sys.exit("FOUT: " + a.program + " bestaat niet")
    port = free_port()
    out = open(a.log, "w")
    # a session of its own: bin/x64sc is a script that starts the real emulator as a child, and killing only the
    # script left the emulator running
    vice = start_vice([VICE, "-default", "+sound"] + ([] if a.nowarp else ["-warp"]) + ["-logfile", os.path.abspath(a.log), "-remotemonitor",
                       "-remotemonitoraddress", f"ip4://127.0.0.1:{port}",
                       "-autostart", os.path.abspath(a.program)], stdout=out, stderr=out)
    group = vice.pid
    limit = a.max or int(60 + len(a.type) * (a.wait + 20))
    # the watchdog lives on when this script is killed (a time-out of run_command)
    waakhond(group, limit)

    def stop(*_):
        raise SystemExit(2)
    signal.signal(signal.SIGTERM, stop)
    if hasattr(signal, "SIGHUP"):          # niet op Windows
        signal.signal(signal.SIGHUP, stop)
    failed = False
    mon = None
    try:
        mon = Monitor(port)
        steps = [None] + a.type
        for n, line in enumerate(steps):
            if line is not None:
                keys = petscii(line)
                while keys:   # the keyboard buffer holds 10 keys
                    part, keys = keys[:10], keys[10:]
                    # wait until the C64 has taken the keys before: the buffer holds 10
                    for _ in range(20):
                        if re.search(r">C:00c6\s+00", mon.run(["m 00c6 00c6"])):
                            break
                        time.sleep(0.25)
                    mon.run(["> 0277 " + " ".join(f"{k:02x}" for k in part), f"> 00c6 {len(part):02x}"])
            sprites = Sprites() if a.sprites else None
            end = time.time() + a.wait
            if line is None:
                # the monitor stopping the C64 while it starts up breaks the autostart: look only once it runs
                time.sleep(min(a.wait, 2.5 if not a.nowarp else 4))
            while time.time() < end:
                if sprites:
                    sprites.sample(mon)
                else:
                    time.sleep(min(0.25, end - time.time()))
            # read until the screen stops changing: the C64 may still be printing
            screen = screen_text(mon.run(["m 0400 07e7"]))
            for _ in range(10):
                time.sleep(1)
                again = screen_text(mon.run(["m 0400 07e7"]))
                if again == screen:
                    break
                screen = again
            print(f"--- scherm {'na de start' if line is None else 'na ' + repr(line)} ---")
            print(screen)
            if sprites:
                sprites.report("na de start" if line is None else "na " + repr(line))
            # an error can run over two screen lines
            for err in re.findall(r"\?[a-z' ]+error(?: +in +\d+)?", screen.replace("\n", "")):
                print("FOUT:", re.sub(r" +", " ", err))
                failed = True
        if a.shot:
            mon.run([f'screenshot "{os.path.abspath(a.shot)}" 2'])
            time.sleep(0.5)
            print("screenshot:", a.shot if os.path.exists(a.shot) else "niet gelukt")
        print("---")
        if failed:
            show_log(a.log)
    finally:
        close(vice, group, mon)
    sys.exit(1 if failed else 0)


def show_log(path, lines=15):
    """The end of VICE's log, without the lines it writes at every start."""
    try:
        text = open(path, errors="replace").read().splitlines()
    except OSError:
        return
    noise = ("VSync: Sync reset", "vice_network_send", "PetMe", "CBM font", "OpenGL:", "GLSL")
    text = [l for l in text if l.strip() and not any(n in l for n in noise)]
    print(f"--- laatste regels van {path} ---")
    for line in text[-lines:]:
        print(line)


def close(vice, group, mon):
    """VICE asked to quit through its monitor, then its whole process group ended."""
    if mon is not None:
        try:
            mon.s.sendall(b"quit\n")
            mon.s.close()
        except OSError:
            pass
    try:
        vice.wait(3)
    except subprocess.TimeoutExpired:
        pass
    for hard in (False, True):
        if not stop_vice(vice, hard):
            return
        time.sleep(1)


if __name__ == "__main__":
    main()
