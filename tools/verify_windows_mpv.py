#!/usr/bin/env python3
"""Regression: repeatedly parse local DASH with an actual Windows libmpv.

Usage: python tools/verify_windows_mpv.py --dll PATH --output-dir NEW_DIRECTORY
The fixture deliberately has no media fragment. Each parse must reach DASH's
fragment error, finish normally, and acknowledge stop. This tests XML/DASH
reinitialization, not decoding. A native crash, timeout, missing DASH support,
or incomplete destruction is a test failure. No network or audio/video output.
"""

import argparse
import ctypes as C
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time


MANIFEST = '''<?xml version="1.0" encoding="utf-8"?>
<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT2S" minBufferTime="PT1S" profiles="urn:mpeg:dash:profile:isoff-on-demand:2011">
  <Period duration="PT2S"><AdaptationSet mimeType="video/mp4" segmentAlignment="true">
    <Representation id="local-video" bandwidth="1000" codecs="avc1.4d401e" width="16" height="16">
      <BaseURL>missing-local-media.mp4</BaseURL><SegmentBase indexRange="0-1"><Initialization range="0-1"/></SegmentBase>
    </Representation>
  </AdaptationSet></Period>
</MPD>
'''


class Event(C.Structure):
    _fields_ = [("event_id", C.c_int), ("error", C.c_int),
                ("reply_userdata", C.c_uint64), ("data", C.c_void_p)]


class LogMessage(C.Structure):
    _fields_ = [("prefix", C.c_char_p), ("level", C.c_char_p),
                ("text", C.c_char_p), ("log_level", C.c_int)]


class EndFile(C.Structure):
    _fields_ = [("reason", C.c_int), ("error", C.c_int),
                ("playlist_entry_id", C.c_int64),
                ("playlist_insert_id", C.c_int64),
                ("playlist_insert_num_entries", C.c_int)]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def child(args):
    # Only affects this isolated test process; no registry/system changes.
    C.WinDLL("kernel32", use_last_error=True).SetErrorMode(0x0001 | 0x0002 | 0x8000)
    dll_directory = os.add_dll_directory(str(args.dll.parent))
    mpv = C.CDLL(str(args.dll))
    signatures = {
        "mpv_client_api_version": (C.c_ulonglong, []),
        "mpv_create": (C.c_void_p, []),
        "mpv_set_option_string": (C.c_int, [C.c_void_p, C.c_char_p, C.c_char_p]),
        "mpv_initialize": (C.c_int, [C.c_void_p]),
        "mpv_request_log_messages": (C.c_int, [C.c_void_p, C.c_char_p]),
        "mpv_command_async": (C.c_int, [C.c_void_p, C.c_uint64, C.POINTER(C.c_char_p)]),
        "mpv_wait_event": (C.POINTER(Event), [C.c_void_p, C.c_double]),
        "mpv_get_property_string": (C.c_void_p, [C.c_void_p, C.c_char_p]),
        "mpv_free": (None, [C.c_void_p]),
        "mpv_terminate_destroy": (None, [C.c_void_p]),
    }
    for name, (result, parameters) in signatures.items():
        function = getattr(mpv, name)
        function.restype = result
        function.argtypes = parameters
    api = mpv.mpv_client_api_version()
    if api >> 16 != 2:
        raise RuntimeError(f"Expected libmpv API major 2, got {api:#x}")
    handle = mpv.mpv_create()
    if not handle:
        raise RuntimeError("mpv_create returned null")
    log = (args.output_dir / "events.jsonl").open("x", encoding="utf-8")
    event_count = 0

    def record(phase, **values):
        nonlocal event_count
        event_count += 1
        if event_count > 10000:
            raise RuntimeError("Unexpected event flood")
        log.write(json.dumps({"phase": phase, **values}, ensure_ascii=False) + "\n")
        log.flush()

    def check(result, operation):
        if result < 0:
            raise RuntimeError(f"{operation} failed: {result}")

    def command(request, *values):
        vector = (C.c_char_p * (len(values) + 1))(
            *(value.encode("utf-8") for value in values), None)
        check(mpv.mpv_command_async(handle, request, vector), values[0])
        record("command", request=request, command=values[0])

    def property_text(name):
        pointer = mpv.mpv_get_property_string(handle, name.encode("ascii"))
        if not pointer:
            return None
        try:
            return C.string_at(pointer).decode("utf-8", errors="replace")
        finally:
            mpv.mpv_free(pointer)

    versions = {}
    completed = 0
    try:
        for name, value in {
            "config": "no", "load-scripts": "no", "vo": "null",
            "ao": "null", "hwdec": "no", "idle": "yes",
            "demuxer": "lavf", "demuxer-lavf-format": "dash",
        }.items():
            check(mpv.mpv_set_option_string(handle, name.encode(), value.encode()), name)
        check(mpv.mpv_request_log_messages(handle, b"warn"), "request log messages")
        check(mpv.mpv_initialize(handle), "initialize")
        versions = {name: property_text(name) for name in ("mpv-version", "ffmpeg-version")}
        record("initialized", api=hex(api), versions=versions)
        manifest = args.output_dir / "synthetic-local.mpd"
        for iteration in range(1, args.iterations + 1):
            record("before-load", iteration=iteration)
            command(iteration, "loadfile", str(manifest), "replace")
            started = False
            ended = False
            load_reply = False
            dash_fragment_error = False
            stop_request = 100000 + iteration
            stop_sent = False
            stop_reply = False
            deadline = time.monotonic() + 12
            while not stop_reply:
                if time.monotonic() >= deadline:
                    raise TimeoutError(f"Iteration {iteration}: missing load/end/stop event")
                event = mpv.mpv_wait_event(handle, 0.1).contents
                if event.event_id == 0:
                    continue
                record("event", iteration=iteration, event=event.event_id,
                       error=event.error, request=event.reply_userdata)
                if event.event_id == 2:
                    message = C.cast(event.data, C.POINTER(LogMessage)).contents
                    text = (message.text or b"").decode("utf-8", errors="replace")
                    prefix = (message.prefix or b"").decode("utf-8", errors="replace")
                    record("log", iteration=iteration, prefix=prefix, text=text[:2000])
                    if prefix.startswith("ffmpeg") and "dash:" in text.lower() and "fragment" in text.lower():
                        dash_fragment_error = True
                elif event.event_id == 5:
                    check(event.error, "command reply")
                    if event.reply_userdata == iteration:
                        load_reply = True
                    elif event.reply_userdata == stop_request:
                        stop_reply = True
                elif event.event_id == 6:
                    started = True
                elif event.event_id == 7:
                    end = C.cast(event.data, C.POINTER(EndFile)).contents
                    record("end-file", iteration=iteration, reason=end.reason, media_error=end.error)
                    if not started or end.reason != 4 or end.error >= 0:
                        raise AssertionError("Expected error end-file for missing local DASH fragment")
                    ended = True
                elif event.event_id == 1:
                    raise RuntimeError("Unexpected shutdown")
                # Await real command replies rather than sleeping after stop.
                if started and ended and load_reply and dash_fragment_error and not stop_sent:
                    command(stop_request, "stop")
                    stop_sent = True
            if not (started and ended and load_reply and dash_fragment_error and stop_sent):
                raise AssertionError("DASH parse or stop acknowledgement not demonstrated")
            completed += 1
            record("iteration-complete", iteration=iteration)
        record("before-destroy")
    finally:
        mpv.mpv_terminate_destroy(handle)
        record("destroy-complete")
        log.close()
        dll_directory.close()
    result = {"completed": completed, "requested": args.iterations,
              "destroyed": True, "api": hex(api), "versions": versions}
    (args.output_dir / "child-result.json").write_text(
        json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(result, ensure_ascii=False), flush=True)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dll", required=True, type=Path)
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--iterations", type=int, default=10)
    parser.add_argument("--child", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    args.dll = args.dll.resolve(strict=True)
    args.output_dir = args.output_dir.resolve()
    if sys.platform != "win32" or C.sizeof(C.c_void_p) != 8:
        parser.error("This check requires 64-bit Python on Windows")
    if not args.dll.is_file() or not 2 <= args.iterations <= 100:
        parser.error("Provide a DLL file and 2 to 100 iterations")
    if args.child:
        return child(args)
    args.output_dir.mkdir(parents=True, exist_ok=False)
    (args.output_dir / "synthetic-local.mpd").write_text(MANIFEST, encoding="utf-8")
    before = digest(args.dll)
    command = [sys.executable, str(Path(__file__).resolve()), "--child",
               "--dll", str(args.dll), "--output-dir", str(args.output_dir),
               "--iterations", str(args.iterations)]
    started = time.monotonic()
    timed_out = False
    try:
        process = subprocess.run(command, capture_output=True, timeout=max(45, args.iterations * 15 + 15))
        return_code = process.returncode
        output = process.stdout + process.stderr
    except subprocess.TimeoutExpired as error:
        timed_out = True
        return_code = None
        output = (error.stdout or b"") + (error.stderr or b"")
    (args.output_dir / "child-output.log").write_bytes(output[-262144:])
    child_path = args.output_dir / "child-result.json"
    details = json.loads(child_path.read_text(encoding="utf-8")) if child_path.exists() else None
    unchanged = digest(args.dll) == before
    passed = (not timed_out and return_code == 0 and unchanged and details is not None
              and details.get("completed") == args.iterations and details.get("destroyed") is True)
    result = {"passed": passed, "dll": str(args.dll), "sha256": before,
              "unchanged": unchanged, "iterations": args.iterations,
              "child_exit": return_code,
              "child_exit_hex": hex(return_code & 0xFFFFFFFF) if return_code is not None else None,
              "timed_out": timed_out, "elapsed_seconds": round(time.monotonic() - started, 3),
              "details": details}
    (args.output_dir / "result.json").write_text(
        json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
