#!/usr/bin/env python3
"""Pure-Python macOS SimConnect TCP client + hands-free in-flight probe trigger.

Connects to MSFS 2024's SimConnect TCP server (127.0.0.1:50500 by default, or auto-discovered
via lsof) over localhost — zero Wine DLLs, zero Alt-Tabbing required.

Usage:
  simconnect-probe.py                         # stream live position/flight state to stdout
  simconnect-probe.py --label run82-nyc-high --trigger-agl 500 --trigger-ias 60
      Wait for flight, then once airborne above 500 ft AGL & 60 kt IAS for 5 s, automatically
      run flight-probe.sh (5 s CPU sample) + gpu-trace.sh (5 s Metal System Trace) and log the
      exact lat/lon/alt/aircraft/camera state at capture time.
"""
import argparse
import os
import socket
import struct
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))

# SimConnect wire constants (from EvenAR/node-simconnect / MSFS 2024 SDK)
PROTO_SUNRISE = 6      # MSFS 2024 (12.2.282174.999, alias "RS")
PROTO_KITTYHAWK = 5    # MSFS 2020 fallback (11.0.62651.3, alias "HK")

FN_OPEN = 0x01
FN_ADD_TO_DATA_DEF = 0x0C
FN_REQUEST_DATA = 0x0E

RECV_EXCEPTION = 1
RECV_OPEN = 2
RECV_QUIT = 3
RECV_SIMOBJECT_DATA = 8

DT_INT32 = 1
DT_FLOAT64 = 4
DT_STRING256 = 9

PERIOD_SECOND = 4
OBJECT_ID_USER = 0
UNUSED = 0xFFFFFFFF

SIMVARS = [
    ("PLANE LATITUDE", "degrees", DT_FLOAT64, "d"),
    ("PLANE LONGITUDE", "degrees", DT_FLOAT64, "d"),
    ("PLANE ALTITUDE", "feet", DT_FLOAT64, "d"),
    ("PLANE ALT ABOVE GROUND", "feet", DT_FLOAT64, "d"),
    ("AIRSPEED INDICATED", "knots", DT_FLOAT64, "d"),
    ("GROUND VELOCITY", "knots", DT_FLOAT64, "d"),
    ("PLANE HEADING DEGREES TRUE", "degrees", DT_FLOAT64, "d"),
    ("VERTICAL SPEED", "feet per minute", DT_FLOAT64, "d"),
    ("SIM ON GROUND", "bool", DT_INT32, "i"),
    ("CAMERA STATE", "enum", DT_INT32, "i"),
    ("TITLE", "", DT_STRING256, "256s"),
]
DATA_FMT = "<" + "".join(sv[3] for sv in SIMVARS)
DATA_SIZE = struct.calcsize(DATA_FMT)


def pad_str256(s: str) -> bytes:
    b = (s or "").encode("latin-1", errors="replace")[:255]
    return b + b"\x00" * (256 - len(b))


class SimConnectTCP:
    def __init__(self, host="127.0.0.1", port=50500, protocol=PROTO_SUNRISE):
        self.host = host
        self.port = port
        self.protocol = protocol
        self.sock = None
        self.send_id = 0
        self.buf = bytearray()

    def _send_packet(self, fn_id: int, payload: bytes) -> int:
        sid = self.send_id
        self.send_id += 1
        size = 16 + len(payload)
        hdr = struct.pack("<IIII", size, self.protocol, 0xF0000000 | fn_id, sid)
        self.sock.sendall(hdr + payload)
        return sid

    def connect(self, app_name="msfs2024-lab-probe"):
        self.sock = socket.create_connection((self.host, self.port), timeout=5.0)
        self.sock.settimeout(2.0)
        if self.protocol == PROTO_SUNRISE:
            alias, maj, min_, bmaj, bmin = b"RS\x00", 12, 2, 282174, 999
        else:
            alias, maj, min_, bmaj, bmin = b"HK\x00", 11, 0, 62651, 3
        payload = pad_str256(app_name) + struct.pack("<IB3sIIII", 0, 0, alias, maj, min_, bmaj, bmin)
        self._send_packet(FN_OPEN, payload)

    def register_telemetry(self, def_id=1, req_id=1):
        for name, units, dtype, _ in SIMVARS:
            payload = (
                struct.pack("<I", def_id)
                + pad_str256(name)
                + pad_str256(units)
                + struct.pack("<IfI", dtype, 0.0, UNUSED)
            )
            self._send_packet(FN_ADD_TO_DATA_DEF, payload)
        req_payload = struct.pack("<IIIIIIII", req_id, def_id, OBJECT_ID_USER, PERIOD_SECOND, 0, 0, 0, 0)
        self._send_packet(FN_REQUEST_DATA, req_payload)

    def recv_messages(self):
        try:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("SimConnect closed socket")
            self.buf.extend(chunk)
        except socket.timeout:
            return []
        msgs = []
        while len(self.buf) >= 12:
            total_size = struct.unpack_from("<I", self.buf, 0)[0]
            if total_size < 12 or total_size > 1 << 20:
                raise ConnectionError(f"Invalid SimConnect packet size {total_size}")
            if len(self.buf) < total_size:
                break
            _, proto, recv_id = struct.unpack_from("<III", self.buf, 0)
            body = bytes(self.buf[12:total_size])
            del self.buf[:total_size]
            msgs.append((recv_id, proto, body))
        return msgs

    def close(self):
        if self.sock:
            try:
                self.sock.close()
            except Exception:
                pass
            self.sock = None


def discover_simconnect_port(default_port: int) -> int:
    # Prefer the configured static port if open; otherwise inspect FlightSimulator2024's TCP listeners.
    try:
        with socket.create_connection(("127.0.0.1", default_port), timeout=0.3):
            return default_port
    except OSError:
        pass
    try:
        pid_out = subprocess.run(
            ["pgrep", "-f", r"S:\\steamapps\\common\\MSFS2024\\FlightSimulator2024.exe"],
            capture_output=True, text=True
        ).stdout.strip().splitlines()
        if pid_out:
            lsof = subprocess.run(
                ["lsof", "-nP", "-a", "-p", pid_out[0], "-iTCP", "-sTCP:LISTEN"],
                capture_output=True, text=True
            ).stdout
            for line in lsof.splitlines():
                if "127.0.0.1:" in line or "*:" in line:
                    part = line.split("LISTEN")[0].strip().split()[-1]
                    port = int(part.rsplit(":", 1)[1])
                    if port >= 1024:
                        return port
    except Exception:
        pass
    return default_port


def parse_simobject_data(body: bytes):
    if len(body) < 28 + DATA_SIZE:
        return None
    vals = struct.unpack_from(DATA_FMT, body, 28)
    title = vals[10].split(b"\x00", 1)[0].decode("latin-1", errors="replace").strip()
    return {
        "lat": vals[0],
        "lon": vals[1],
        "alt_msl": vals[2],
        "alt_agl": vals[3],
        "ias": vals[4],
        "gs": vals[5],
        "hdg": vals[6],
        "vs": vals[7],
        "on_ground": vals[8],
        "cam": vals[9],
        "title": title,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=50500)
    ap.add_argument("--label", default="")
    ap.add_argument("--trigger-agl", type=float, default=0.0, help="Auto-capture once alt_agl >= this (ft)")
    ap.add_argument("--trigger-ias", type=float, default=0.0, help="Auto-capture once ias >= this (kt)")
    ap.add_argument("--trigger-hold", type=int, default=5, help="Consecutive seconds meeting trigger before capture")
    ap.add_argument("--trace-sec", type=int, default=5, help="Metal System Trace duration in seconds")
    ap.add_argument("--no-trace", action="store_true", help="Skip gpu-trace.sh (run flight-probe.sh only)")
    args = ap.parse_args()

    out_tsv = os.path.join(HERE, f"simconnect-{args.label}.tsv") if args.label else None
    tsv_fp = None
    if out_tsv:
        tsv_fp = open(out_tsv, "w", buffering=1)
        tsv_fp.write("ts\tlat\tlon\talt_msl\talt_agl\tias\tgs\thdg\tvs\ton_ground\tcam\ttitle\n")

    print(f"waiting for MSFS 2024 SimConnect on {args.host}:{args.port} (auto-discover fallback)...", flush=True)
    sc = None
    opened = False
    hold_secs = 0
    captured = False
    proto = PROTO_SUNRISE

    while True:
        if sc is None:
            port = discover_simconnect_port(args.port)
            try:
                client = SimConnectTCP(args.host, port, protocol=proto)
                client.connect()
                sc = client
                opened = False
                print(f"connected to {args.host}:{port} (proto={proto}), waiting for ID_OPEN...", flush=True)
            except OSError:
                time.sleep(1.0)
                continue

        try:
            msgs = sc.recv_messages()
        except ConnectionError as e:
            print(f"disconnected ({e}); retrying...", flush=True)
            sc.close()
            sc = None
            if not opened and proto == PROTO_SUNRISE:
                proto = PROTO_KITTYHAWK
            if captured:
                break
            time.sleep(1.0)
            continue

        for recv_id, _, body in msgs:
            if recv_id == RECV_OPEN:
                app = body[:256].split(b"\x00", 1)[0].decode("latin-1", errors="replace")
                print(f"SimConnect OPEN: {app}", flush=True)
                opened = True
                sc.register_telemetry()
            elif recv_id == RECV_EXCEPTION:
                exc, send_id, idx = struct.unpack_from("<III", body, 0)
                print(f"SimConnect EXCEPTION: code={exc} send_id={send_id} idx={idx}", flush=True)
            elif recv_id == RECV_QUIT:
                print("SimConnect QUIT received; exiting.", flush=True)
                sc.close()
                if tsv_fp:
                    tsv_fp.close()
                return
            elif recv_id == RECV_SIMOBJECT_DATA:
                d = parse_simobject_data(body)
                if not d:
                    continue
                now = time.strftime("%H:%M:%S")
                line = (f"{now}  ({d['lat']:.4f}, {d['lon']:.4f})  MSL={d['alt_msl']:6.0f}ft  "
                        f"AGL={d['alt_agl']:5.0f}ft  IAS={d['ias']:5.1f}kt  HDG={d['hdg']:5.1f}  "
                        f"VS={d['vs']:+6.0f}  GND={d['on_ground']}  CAM={d['cam']}  [{d['title']}]")
                print(line, flush=True)
                if tsv_fp:
                    tsv_fp.write(
                        f"{now}\t{d['lat']:.6f}\t{d['lon']:.6f}\t{d['alt_msl']:.1f}\t{d['alt_agl']:.1f}\t"
                        f"{d['ias']:.1f}\t{d['gs']:.1f}\t{d['hdg']:.1f}\t{d['vs']:.1f}\t"
                        f"{d['on_ground']}\t{d['cam']}\t{d['title']}\n"
                    )

                if args.label and not captured and (args.trigger_agl > 0 or args.trigger_ias > 0):
                    # cam 2 = cockpit, 3 = external; ignore menus/pause where ias & agl are 0
                    meets = (
                        d["on_ground"] == 0
                        and d["alt_agl"] >= args.trigger_agl
                        and d["ias"] >= args.trigger_ias
                    )
                    if meets:
                        hold_secs += 1
                        if hold_secs == 1:
                            print(f"TRIGGER ARMED ({hold_secs}/{args.trigger_hold}s)...", flush=True)
                        if hold_secs >= args.trigger_hold:
                            captured = True
                            print(f"\n=== AUTO-TRIGGER FIRED at {now}: {line} ===", flush=True)
                            print("Running flight-probe.sh (5s CPU sample)...", flush=True)
                            r1 = subprocess.run(
                                ["/bin/sh", os.path.join(HERE, "flight-probe.sh"), args.label],
                                capture_output=True, text=True
                            )
                            print(r1.stdout, flush=True)
                            if r1.stderr:
                                print(r1.stderr, flush=True)
                            try:
                                pid_out = subprocess.check_output(
                                    ["pgrep", "-f", r"MSFS2024\\FlightSimulator2024\.exe"],
                                    text=True
                                ).strip().splitlines()
                                if pid_out:
                                    pid = pid_out[0]
                                    fp_txt = os.path.join(HERE, f"footprint-{args.label}.txt")
                                    fp_json = os.path.join(HERE, f"footprint-{args.label}.json")
                                    print(f"Capturing footprint snapshot (pid {pid}) -> {fp_txt}...", flush=True)
                                    r_fp = subprocess.run(
                                        ["footprint", "-p", pid, "-j", fp_json],
                                        capture_output=True, text=True
                                    )
                                    with open(fp_txt, "w") as f:
                                        f.write(r_fp.stdout)
                                    print("\n".join(r_fp.stdout.splitlines()[:25]), flush=True)
                            except Exception as e:
                                print(f"footprint snapshot skipped: {e}", flush=True)
                            if not args.no_trace:
                                print(f"Running gpu-trace.sh ({args.trace_sec}s Metal System Trace)...", flush=True)
                                r2 = subprocess.run(
                                    ["/bin/sh", os.path.join(HERE, "gpu-trace.sh"), args.label, str(args.trace_sec)],
                                    capture_output=True, text=True
                                )
                                print(r2.stdout, flush=True)
                                if r2.stderr:
                                    print(r2.stderr, flush=True)
                            print(f"=== AUTO-CAPTURE COMPLETE for {args.label} ===\n", flush=True)
                            subprocess.Popen(["afplay", "/System/Library/Sounds/Glass.aiff"])
                    else:
                        hold_secs = 0


if __name__ == "__main__":
    main()
